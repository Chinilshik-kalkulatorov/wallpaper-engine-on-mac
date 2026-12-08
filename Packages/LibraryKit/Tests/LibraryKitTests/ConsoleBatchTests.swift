import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

// The download plan in batches (increment 9): lines of several console commands, the calibration
// from `workshop_log.txt`, the progress per item. Logs are written by hand in the shapes seen on
// this Mac on 2026-11-28 (CR LF, `[yyyy-MM-dd HH:mm:ss] [AppID 431960] …`), with invented ids.

func logStamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone.current
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return "[\(formatter.string(from: date))]"
}

/// Lines of `workshop_log.txt`, CR LF.
func workshopLog(_ lines: [(Date, String)]) -> String {
    lines.map { "\(logStamp($0.0)) [AppID 431960] \($0.1)\r\n" }.joined()
}

@Suite struct ConsoleBatchTests {
    func storeWithWanted(_ scratch: Scratch, ids: [String]) throws -> LibraryStore {
        let store = try makeStore(scratch)
        try store.saveWantedList(name: "subs", kind: .subscriptions, source: "test", declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        return store
    }

    @Test func thePlanIsWrittenAsBatchesOfCommands() throws {
        let scratch = Scratch("console")
        defer { scratch.remove() }
        let ids = ["111", "222", "333", "444", "555"]
        let store = try storeWithWanted(scratch, ids: ids)
        let plan = try store.sizePlan(order: .list, freeBytes: 500 * ByteCount.gibibyte)
        var options = LibraryStore.CommandOptions()
        let single = try LibraryStore.downloadCommands(plan: plan, options: options)
        #expect(single.files[0].text == ids.map { "workshop_download_item 431960 \($0)\n" }.joined())
        #expect(single.batches.count == 5 && single.commandsPerLine == 1)
        options.commandsPerLine = 2
        let batched = try LibraryStore.downloadCommands(plan: plan, options: options)
        #expect(batched.batches.map(\.workshopIDs) == [["111", "222"], ["333", "444"], ["555"]])
        #expect(batched.batches[0].line == "workshop_download_item 431960 111; workshop_download_item 431960 222")
        #expect(batched.files[0].text.split(separator: "\n").count == 3 && batched.itemCount == 5)
        options.commandsPerLine = 51
        #expect(libraryError { _ = try LibraryStore.downloadCommands(plan: plan, options: options) }?.kind == "invalid")
        options.commandsPerLine = 0
        #expect(libraryError { _ = try LibraryStore.downloadCommands(plan: plan, options: options) }?.kind == "invalid")
    }

    @Test func requestLinesAreRead() {
        var signals = SteamLogSignals()
        let moment = Date(timeIntervalSince1970: 1_790_000_000)
        signals.readWorkshopLog(workshopLog([
            (moment, "Download item 111 requested by app"),
            (moment.addingTimeInterval(1), "Starting Workshop download job (requested item 111 )"),
            (moment.addingTimeInterval(9), "Download item 111 result : OK"),
            (moment.addingTimeInterval(10), "Download item 222 requested by app"),
        ]) + "[2026-11-29 10:00:00] [AppID 480] Download item 999 requested by app\r\n")
        #expect(signals.requestedAt["111"]?.timeIntervalSince1970 == moment.timeIntervalSince1970)
        #expect(signals.requestedAt["222"] != nil && signals.requestedAt["999"] == nil)
        // The request line does not change the last event the bridge decides with.
        #expect(signals.itemEvents["111"]?.isOK == true && signals.itemEvents["222"] == nil)
    }

    @Test func everyCommandSeenMeansBatchesAndOnlyTheFirstMeansOne() throws {
        let scratch = Scratch("console")
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        #expect(try store.consoleCalibration() == ConsoleCalibration())
        #expect(try store.consoleCalibration().commandsPerLine == ConsoleCalibration.trialBatch)
        let copied = Date().addingTimeInterval(-120)
        let bridge = steam.bridge()

        // No log at all.
        #expect(try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: copied, bridge: bridge).outcome == .noLog)

        // A log written before the copy says nothing.
        steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(-30), "Download item 111 requested by app"),
            (copied.addingTimeInterval(-29), "Download item 222 requested by app"),
            (copied.addingTimeInterval(-28), "Download item 333 requested by app"),
        ]))
        let before = try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: copied, bridge: bridge)
        #expect(before.outcome == .nothingYet && before.seen.isEmpty && !before.changed && before.calibration.mode == .unknown)

        // Every id after the copy: batches.
        steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(-30), "Download item 111 requested by app"),
            (copied.addingTimeInterval(2), "Download item 111 requested by app"),
            (copied.addingTimeInterval(2), "Download item 222 requested by app"),
            (copied.addingTimeInterval(3), "Download item 333 requested by app"),
        ]))
        let all = try store.checkConsoleBatch(workshopIDs: ["111", "222", "333"], copiedAt: copied, bridge: bridge)
        #expect(all.outcome == .batches && all.changed && all.seen == ["111", "222", "333"])
        #expect(try store.consoleCalibration().mode == .batches && store.consoleCalibration().commandsPerLine == 50)

        // Only the first of a later line: one command per line; earlier lines of the others do not count.
        let later = copied.addingTimeInterval(60)
        steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(2), "Download item 444 requested by app"),
            (later.addingTimeInterval(1), "Download item 555 requested by app"),
        ]))
        let first = try store.checkConsoleBatch(workshopIDs: ["555", "444", "666"], copiedAt: later, bridge: bridge)
        #expect(first.outcome == .single && first.missing == ["444", "666"] && first.changed)
        let stored = try store.consoleCalibration()
        #expect(stored.mode == .single && stored.commandsPerLine == 1 && stored.decidedAt != nil && stored.evidence != nil)

        // Some but not only the first, and a line of one command: nothing decided.
        steam.writeLog("workshop_log.txt", workshopLog([(later.addingTimeInterval(5), "Download item 777 requested by app")]))
        #expect(try store.checkConsoleBatch(workshopIDs: ["888", "777"], copiedAt: later, bridge: bridge).outcome == .inconclusive)
        #expect(try store.checkConsoleBatch(workshopIDs: ["777"], copiedAt: later, bridge: bridge).outcome == .inconclusive)
        #expect(try store.consoleCalibration().mode == .single)

        // It can be reset.
        try store.resetConsoleCalibration()
        #expect(try store.consoleCalibration() == ConsoleCalibration())
        // It is kept in the library: another store object on the same root reads it.
        try store.setConsoleCalibration(.batches, evidence: "test")
        let reopened = try LibraryStore(root: store.paths.root, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        #expect(try reopened.consoleCalibration().mode == .batches)
        #expect(libraryError { _ = try store.checkConsoleBatch(workshopIDs: ["abc"], copiedAt: later, bridge: bridge) }?.kind == "invalid")
    }

    @Test func theProgressOfEachItemComesFromTheLogAndTheLibrary() throws {
        let scratch = Scratch("console")
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 500 * ByteCount.gibibyte))
        let ids = ["101", "202", "303", "404", "505", "606", "707"]
        try store.saveWantedList(name: "subs", kind: .subscriptions, source: "test", declaredTotal: nil, entries: ids.map { WantedEntry(workshopID: $0) })
        // 101 is in the library.
        makeVideoItem(at: scratch.sub("own/101"))
        _ = try store.importItem(from: scratch.sub("own/101"), options: { var o = ImportOptions(); o.workshopID = "101"; return o }())
        let start = Date().addingTimeInterval(-600)
        steam.writeLog("workshop_log.txt", workshopLog([
            (start, "Download item 202 requested by app"),
            (start.addingTimeInterval(1), "Download item 303 requested by app"),
            (start.addingTimeInterval(2), "Starting Workshop download job (requested item 303 )"),
            (start.addingTimeInterval(3), "Download item 404 requested by app"),
            (start.addingTimeInterval(4), "Starting Workshop download job (requested item 404 )"),
            (start.addingTimeInterval(9), "Download item 404 result : OK"),
            (start.addingTimeInterval(10), "Download item 505 requested by app"),
            (start.addingTimeInterval(11), "Starting Workshop download job (requested item 505 )"),
            (start.addingTimeInterval(12), "Download item 505 result : No subscription"),
            (start.addingTimeInterval(20), "Starting Workshop download job (requested item 606 )"),
            (start.addingTimeInterval(21), "Download item 606 result : Failure"),
            (start.addingTimeInterval(30), "Download item 606 requested by app"),
        ]))
        let plan = try store.sizePlan(order: .list, freeBytes: 500 * ByteCount.gibibyte)
        let rows = try store.downloadProgress(plan: plan, bridge: steam.bridge())
        let states = Dictionary(uniqueKeysWithValues: rows.map { ($0.workshopID, $0.state) })
        #expect(states == ["101": .imported, "202": .requested, "303": .downloading, "404": .downloaded, "505": .failed, "606": .requested, "707": .notRequested])
        #expect(rows.first { $0.workshopID == "505" }?.result == "No subscription")
        // Lines before `since` are left out.
        let recent = try store.downloadProgress(workshopIDs: ["202", "606"], signals: try steam.bridge().workshopLogSignals(), since: start.addingTimeInterval(25))
        #expect(recent.map(\.state) == [.notRequested, .requested])
    }

    @Test func onlyFourSteamAddressesAreAllowed() {
        #expect(SteamAddresses.isAllowed("steam://open/console"))
        #expect(SteamAddresses.isAllowed(SteamAddresses.subscriptionsPage) && SteamAddresses.isAllowed(SteamAddresses.favouritesPage))
        #expect(SteamAddresses.subscriptionsPage == "steam://openurl/https://steamcommunity.com/my/myworkshopfiles/?appid=431960&browsefilter=mysubscriptions")
        #expect(SteamAddresses.favouritesPage.hasSuffix("browsefilter=myfavorites"))
        #expect(SteamAddresses.communityFilePage("123") == "steam://url/CommunityFilePage/123")
        #expect(SteamAddresses.isAllowed("steam://url/CommunityFilePage/123"))
        for address in ["steam://url/CommunityFilePage/123;x", "steam://url/CommunityFilePage/0123", "steam://run/431960", "steam://openurl/https://example.com",
                        "steam://open/console ", "https://steamcommunity.com/"] {
            #expect(!SteamAddresses.isAllowed(address), "\(address)")
        }
        #expect(SteamAddresses.communityFilePage("12a") == nil)
    }

    @Test func theCommandsTakeBatchesAndTheCalibration() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        let list = harness.file("ids.txt", "111\n222\n333\n444\n")
        #expect(await harness.run("wanted", "import", list).exitCode == 0)
        let two = await harness.run("wanted", "commands", "--order", "list", "--per-line", "2")
        #expect(two.exitCode == 0)
        #expect(two.output == "workshop_download_item 431960 111; workshop_download_item 431960 222\nworkshop_download_item 431960 333; workshop_download_item 431960 444\n")
        let auto = await harness.run("wanted", "commands", "--order", "list", "--per-line", "auto")
        #expect(auto.output.split(separator: "\n").first?.components(separatedBy: "; ").count == 3)
        #expect(await harness.run("wanted", "commands", "--per-line", "99").exitCode == LibraryCLI.exitUsage)

        let copied = Date().addingTimeInterval(60)
        harness.steam.writeLog("workshop_log.txt", workshopLog([
            (copied.addingTimeInterval(1), "Download item 111 requested by app"),
            (copied.addingTimeInterval(1), "Download item 222 requested by app"),
            (copied.addingTimeInterval(1), "Download item 333 requested by app"),
        ]))
        let check = await harness.run("wanted", "console", "check", "--since", String(Int(copied.timeIntervalSince1970)), "111", "222", "333")
        #expect(check.exitCode == 0 && check.output.contains("batches: 3 of 3"), "\(check.output)\(check.errorOutput)")
        let shown = await harness.run("--json", "wanted", "console")
        #expect(shown.output.contains("\"mode\" : \"batches\""))
        let auto50 = await harness.run("wanted", "commands", "--order", "list", "--per-line", "auto")
        #expect(auto50.output.split(separator: "\n").count == 1)
        #expect(await harness.run("wanted", "console", "reset").output.contains("not tried yet"))
        let progress = await harness.run("wanted", "progress")
        #expect(progress.exitCode == 0 && progress.output.contains("requested 3") && progress.output.contains("not-requested 1"))
    }
}
