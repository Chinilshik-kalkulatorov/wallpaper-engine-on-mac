import Foundation
import Testing
@testable import LibraryKit

/// Every reason for which a download in the Steam folders is not taken yet has a code and the
/// parts it is made of next to LibraryKit's own line (increment 5): the window says them in
/// Russian and offers the console command where one helps. The lines themselves (`reasons`)
/// are what they were.
@Suite struct WaitReasonTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let policy = SteamBridge.Policy()

    private func base(age: Double, hasShaders: Bool = true) -> SteamBridge.CompletenessInput {
        SteamBridge.CompletenessInput(kind: .baseDepot, hasProject: false, isBase: hasShaders, newestChange: now.addingTimeInterval(-age),
                                      partialFiles: [], totalBytes: 100, manifestPresent: false, manifestEntry: nil, itemEvent: nil,
                                      appUpdateStartedAt: nil, appUpdateInProgress: false, now: now)
    }

    private func item(age: Double, hasProject: Bool = true) -> SteamBridge.CompletenessInput {
        SteamBridge.CompletenessInput(kind: .workshopItem, hasProject: hasProject, isBase: false, newestChange: now.addingTimeInterval(-age),
                                      partialFiles: [], totalBytes: 100, manifestPresent: false, manifestEntry: nil, itemEvent: nil,
                                      appUpdateStartedAt: nil, appUpdateInProgress: false, now: now)
    }

    /// The plain decision is the detailed one with the lines taken out: nothing else differs.
    private func decide(_ input: SteamBridge.CompletenessInput) -> [SteamWaitReason] {
        let detailed = SteamBridge.decideInDetail(input, policy: policy)
        let plain = SteamBridge.decide(input, policy: policy)
        #expect(plain.reasons == detailed.reasons.map(\.text))
        #expect(plain.complete == detailed.complete && plain.notes == detailed.notes && plain.endSignal == detailed.endSignal)
        #expect(detailed.complete == detailed.reasons.isEmpty)
        return detailed.reasons
    }

    @Test func theConsoleLogReasonsOfTheBaseDepotCarryTheCommandWhereItHelps() {
        // A start with no end, fresh: the download is running. No command helps; waiting does.
        var running = base(age: 120)
        running.depot.inProgress = true
        running.depot.startedAt = now.addingTimeInterval(-130)
        var reasons = decide(running)
        #expect(reasons.map(\.code) == [.depotRunning] && reasons[0].command == nil)
        #expect(reasons[0].text == "console_log.txt: the download of depot 431961 started and Steam has not logged its end yet")

        // The same start two hours later: Steam was closed or the download stalled.
        var stalled = base(age: 7200)
        stalled.depot.inProgress = true
        stalled.depot.startedAt = now.addingTimeInterval(-7300)
        reasons = decide(stalled)
        #expect(reasons.map(\.code) == [.depotStalled])
        #expect(reasons[0].command == "download_depot 431960 431961")
        #expect(reasons[0].text.contains("never logged its end") && reasons[0].text.contains("download_depot 431960 431961"))

        // The last word of the console is a failure.
        var failed = base(age: 7200)
        failed.depot.failure = "Disk write failure"
        failed.depot.failedAt = now.addingTimeInterval(-7200)
        reasons = decide(failed)
        #expect(reasons.map(\.code) == [.depotFailed] && reasons[0].detail == "Disk write failure")
        #expect(reasons[0].command == SteamWaitReason.baseCommand)
        #expect(SteamWaitReason.baseCommand == "download_depot 431960 431961")
    }

    @Test func theQuietPeriodsCarryTheirNumbers() {
        // Changed a moment ago.
        var reasons = decide(base(age: 12))
        #expect(reasons.map(\.code) == [.changedRecently] && reasons[0].seconds == 12 && reasons[0].waitSeconds == 60)
        // Quiet for ten minutes and no log says anything: an hour is waited for.
        reasons = decide(base(age: 600))
        #expect(reasons.map(\.code) == [.noEndLogged] && reasons[0].seconds == 600 && reasons[0].waitSeconds == 3600)
        #expect(reasons[0].command == nil, "nothing to type: Steam may simply be done")
        // After the hour it is taken (as provisional): no reason is left.
        #expect(decide(base(age: 3700)).isEmpty)
        // No shaders folder yet.
        reasons = decide(base(age: 12, hasShaders: false))
        #expect(reasons.map(\.code) == [.noShaders, .changedRecently])
        #expect(decide(item(age: 300, hasProject: false)).map(\.code) == [.noProject])
    }

    @Test func theSoftReasonsOfAnItemSayWhenTheyStopCounting() {
        var input = item(age: 300)
        input.partialFiles = ["a.tmp", "b.part", "c.download", "d.tmp"]
        input.itemEvent = .started(at: now.addingTimeInterval(-200))
        input.manifestPresent = true
        var reasons = decide(input)
        #expect(reasons.map(\.code) == [.partialFiles, .workshopStarted, .notInManifest])
        #expect(reasons[0].count == 4 && reasons[0].detail == "a.tmp, b.part, c.download")
        #expect(reasons.allSatisfy { $0.acceptedAfterSeconds == 900 }, "taken anyway after the long quiet period")
        #expect(reasons.allSatisfy { $0.text.hasSuffix("(accepted after 15 min without changes)") })
        #expect(reasons.allSatisfy { $0.command == nil })

        input = item(age: 300)
        input.itemEvent = .finished(result: "Failure", at: now.addingTimeInterval(-100))
        reasons = decide(input)
        #expect(reasons.map(\.code) == [.workshopResult] && reasons[0].detail == "Failure")

        // An update of the app that is logged as running holds a depot folder back.
        var depot = base(age: 300)
        depot.appUpdateInProgress = true
        depot.appUpdateStartedAt = now.addingTimeInterval(-400)
        reasons = decide(depot)
        #expect(reasons.map(\.code) == [.noEndLogged, .appUpdateRunning], "\(reasons.map(\.code))")
    }

    /// The scan and the import pass hand the reasons on, one for one with their lines.
    @Test func theScanAndTheImportEventCarryTheReasons() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let depot = steam.root.appendingPathComponent("steamapps/content/app_431960/depot_431961", isDirectory: true)
        try FileManager.default.createDirectory(at: depot.appendingPathComponent("assets/shaders"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: depot.appendingPathComponent("assets/shaders/a.frag"))
        // The files are a day old and the console logged a start two hours ago and no end.
        let old = Date().addingTimeInterval(-86_400)
        for path in ["assets/shaders/a.frag", "assets/shaders", "assets", ""] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: depot.appendingPathComponent(path).path)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let started = formatter.string(from: Date().addingTimeInterval(-7200))
        steam.writeLog("console_log.txt", "[\(started)] Downloading depot 431961 (6301 files, 359 MB) ... \r\n")

        let bridge = SteamBridge(steamRoot: steam.root)
        let scan = bridge.scan()
        let download = try #require(scan.downloads.first { $0.kind == .baseDepot })
        #expect(!download.isComplete)
        #expect(download.waitReasons.map(\.code) == [.depotStalled], "\(download.reasons)")
        #expect(download.waitReasons.map(\.text) == download.reasons)
        let json = String(decoding: try JSONEncoder().encode(download), as: UTF8.self)
        #expect(json.contains("\"waitReasons\"") && json.contains("\"depot-stalled\"") && json.contains("download_depot 431960 431961"), "\(json)")

        let store = try LibraryStore(root: scratch.url.appendingPathComponent("library", isDirectory: true))
        var importer = SteamImporter(store: store, bridge: bridge)
        let events = importer.pass(requireStable: false).events
        let waiting = try #require(events.first { $0.isBase })
        #expect(waiting.kind == .waiting && waiting.waitReasons?.map(\.code) == [.depotStalled])
        #expect(waiting.waitReasons?.first?.command == "download_depot 431960 431961")
        #expect(waiting.detail == download.reasons.joined(separator: "; "))
    }

    @Test func aReasonGoesThroughJSONUnchanged() throws {
        let reason = SteamWaitReason(.noEndLogged, "no end of the download is logged", seconds: 600, waitSeconds: 3600)
        let data = try JSONEncoder().encode(reason)
        #expect(try JSONDecoder().decode(SteamWaitReason.self, from: data) == reason)
        #expect(Set(SteamWaitReason.Code.allCases.map(\.rawValue)).count == SteamWaitReason.Code.allCases.count)
    }
}
