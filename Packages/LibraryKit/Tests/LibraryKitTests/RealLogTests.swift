import Foundation
import Testing
@testable import LibraryKit

// What the first real downloads on this Mac (2026-11-28) wrote into Steam's logs, and what the
// library makes of it. The lines below are the real ones with the account's folder replaced.

private let realConsoleStart = "[2026-11-28 11:01:47] Downloading depot 431961 (6301 files, 359 MB) ... "
private func realConsoleEnd(_ folder: String, stamp: String = "2026-11-28 11:02:12") -> String {
    // The client writes the Steam folder with `/` and what it appends with `\`.
    let marker = "/steamapps/content/"
    var written = folder
    if let range = folder.range(of: marker) {
        written = String(folder[..<range.lowerBound]) + folder[range.lowerBound...].replacingOccurrences(of: "/", with: "\\")
    }
    return "[\(stamp)] Depot download complete : \"\(written)\" (manifest 5060075082323178717) "
}

private let realContentLog = """
    [2026-11-28 11:01:46] HTTP (CDN,31) - fastly.cdn.steampipe.steamcontent.com (0.0.0.0:0 / 0.0.0.0:0, host: fastly.cdn.steampipe.steamcontent.com): AuthenticateDepotID (431961) - Success!
    [2026-11-28 11:01:47] AppID 431960 update started : download 0/377269744, store 0/0, reuse 0/0, delta 0/0, stage 0/826555680
    [2026-11-28 11:01:47] Downloading 3615 chunks for depot 431961 (5060075082323178717)
    [2026-11-28 11:03:00] Current download rate: 0.000 Mbps
    [2026-11-28 11:04:24] AppID 431960 scheduler update : Priority First, not played for 87816157 seconds, update disabled for 0 seconds
    [2026-11-28 11:04:24] AppID 431960 Workshop update changed : Running Update,
    [2026-11-28 11:04:26] AppID 431960 update started : download 0/4031472, store 0/0, reuse 0/0, delta 0/0, stage 0/4421752
    [2026-11-28 11:04:26] AppID 431960 Workshop update changed : Running Update,Downloading,Staging,
    [2026-11-28 11:04:26] Downloading 6 chunks for depot 431960 (7352253928540628746)
    [2026-11-28 11:04:28] AppID 431960 Workshop update changed : Running Update,Committing,
    [2026-11-28 11:04:28] AppID 431960 Workshop update changed : None
    [2026-11-28 11:04:28] AppID 431960 scheduler finished : removed from schedule (result No Error, state 0x0)
    """

private let realWorkshopLog = """
    [2026-11-28 11:04:24] [AppID 431960] Loaded workshop items in "/Users/someone/Library/Application Support/Steam/steamapps/workshop" (0 installed, 0 needed)
    [2026-11-28 11:04:24] [AppID 431960] Download item 9000000119 requested by app
    [2026-11-28 11:04:24] [AppID 431960] Starting Workshop download job (requested item 9000000119 )
    [2026-11-28 11:04:24] [AppID 431960] Item info for 1 item(s) (unknown only): revision 0, 1 update(s), 0 private, update time 1795845839
    [2026-11-28 11:04:24] [AppID 431960] Detected workshop change (latest from server) : changed cached item 9000000119, new manifest 7352253928540628746
    [2026-11-28 11:04:28] [AppID 431960] Download item 9000000119 result : OK
    [2026-11-28 11:04:28] [AppID 431960] Finished Workshop download job : No Error
    [2026-11-28 11:04:28] [AppID 431960] Item change feed returned Ignored (revision 0, cursor 0)
    """

/// The text as Steam writes it: every line ends with CR LF.
private func crlf(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).joined(separator: "\r\n") + "\r\n"
}

private let someBase = "/Users/someone/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_431960/depot_431961"

@Suite struct RealLogTests {
    @Test func theConsoleLogIsADownloadLogOfTheSteamRootOnly() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let gate = SteamGate(steamRoot: steam.root)
        let bundle = try #require(gate.roots.first { $0.kind == .bundleInternal })
        #expect(try gate.location(in: gate.steamRoot, "logs/console_log.txt").rule == .downloadLog)
        #expect(libraryError { _ = try gate.location(in: bundle, "logs/console_log.txt") }?.kind == "steamAccessDenied")
        for forbidden in ["logs/connection_log.txt", "logs/console_log.previous.txt", "logs/webhelper.txt", "logs/steamui_login.txt", "logs"] {
            #expect(libraryError { _ = try gate.location(in: gate.steamRoot, forbidden) }?.kind == "steamAccessDenied", "\(forbidden)")
        }
        // It is read as a tail, like the other two, and never as a whole.
        steam.writeLog("console_log.txt", realConsoleStart + "\n")
        let log = try gate.location(in: gate.steamRoot, "logs/console_log.txt")
        #expect(try gate.readTail(log).contains("Downloading depot 431961"))
        #expect(libraryError { _ = try gate.readText(log) }?.kind == "steamAccessDenied")
    }

    @Test func theRealLinesOfADepotDownloadAreRead() throws {
        var signals = SteamLogSignals()
        signals.readConsoleLog(crlf("""
            [2026-11-28 11:01:33] Logged in something that is not looked at
            \(realConsoleStart)
            \(realConsoleEnd(someBase))
            """))
        try #require(signals.depotEvents.count == 2)
        if case .started(let at) = signals.depotEvents[0] { #expect(at != nil) } else { Issue.record("a start is expected first") }
        guard case .completed(let path, let at) = signals.depotEvents[1] else { Issue.record("an end is expected second"); return }
        #expect(path == someBase)           // one kind of separator
        #expect(at != nil)

        let evidence = signals.depotEvidence(forFolder: someBase)
        #expect(evidence.completionLogged)
        #expect(evidence.inProgress == false)
        #expect(evidence.failure == nil)
        #expect(evidence.completedAt == SteamLogSignals.timestamp(of: "[2026-11-28 11:02:12] x"))
        // Another folder with the same depot has no word from this log.
        let other = signals.depotEvidence(forFolder: "/Volumes/Games/SteamLibrary/steamapps/content/app_431960/depot_431961")
        #expect(other.completionLogged == false)
        #expect(other.inProgress == false)
    }

    @Test func otherDepotsAndOtherAppsAreNotKept() {
        var signals = SteamLogSignals()
        signals.readConsoleLog("""
            [2026-11-28 10:00:00] Downloading depot 481 (10 files, 1 MB) ...
            [2026-11-28 10:00:05] Depot download complete : "/Users/someone/Library/Application Support/Steam\\steamapps\\content\\app_480\\depot_481" (manifest 1)
            [2026-11-28 10:01:00] Depot download failed : Manifest not available (No subscription)
            [2026-11-28 10:02:00] Depot download complete : "/Users/someone/Library/Application Support/Steam\\steamapps\\content\\app_431960\\item_9000000119" (manifest 2)
            [2026-11-28 10:03:00] Depot download complete : no quoted folder here
            """)
        // Of the five lines one is about app 431960. The failure belongs to no download of the base depot.
        #expect(signals.depotEvents == [.completed(path: "/Users/someone/Library/Application Support/Steam/steamapps/content/app_431960/item_9000000119",
                                                   at: SteamLogSignals.timestamp(of: "[2026-11-28 10:02:00] x"))])
        let item = signals.depotEvidence(forFolder: "/Users/someone/Library/Application Support/Steam/steamapps/content/app_431960/item_9000000119")
        #expect(item.completionLogged)
        #expect(signals.depotEvidence(forFolder: someBase).completionLogged == false)
    }

    @Test func aStartWithoutAnEndAndAFailureAreKept() {
        var signals = SteamLogSignals()
        signals.readConsoleLog(realConsoleStart + "\n")
        var evidence = signals.depotEvidence(forFolder: someBase)
        #expect(evidence.inProgress)
        #expect(evidence.startedAt != nil)
        #expect(evidence.completionLogged == false)

        // The same log read on: the download failed.
        signals.readConsoleLog("[2026-11-28 11:05:00] Depot download failed : Manifest not available (No connection)\n")
        evidence = signals.depotEvidence(forFolder: someBase)
        #expect(evidence.inProgress == false)
        #expect(evidence.failure == "Manifest not available (No connection)")

        // A second try that ends well takes the failure back.
        signals.readConsoleLog(realConsoleStart + "\n" + realConsoleEnd(someBase, stamp: "2026-11-28 11:20:00") + "\n")
        evidence = signals.depotEvidence(forFolder: someBase)
        #expect(evidence.failure == nil)
        #expect(evidence.inProgress == false)
        #expect(evidence.completionLogged)

        // A new download after the end: the old end does not speak for what is being written now.
        signals.readConsoleLog("[2026-11-28 12:00:00] Downloading depot 431961 (6301 files, 359 MB) ... \n")
        evidence = signals.depotEvidence(forFolder: someBase)
        #expect(evidence.completionLogged)
        #expect(evidence.inProgress)
    }

    @Test func theRealContentLogEndsWithTheSchedulerLine() {
        var signals = SteamLogSignals()
        signals.readContentLog(crlf(realContentLog))
        // The Workshop job ended; nothing in this log says that the depot download ended.
        #expect(signals.appUpdateInProgress == false)
        #expect(signals.appUpdateStartedAt == SteamLogSignals.timestamp(of: "[2026-11-28 11:04:26] x"))
        #expect(signals.appUpdateEndedAt == nil)

        var running = SteamLogSignals()
        running.readContentLog(crlf(realContentLog.split(separator: "\n").prefix(3).joined(separator: "\n")))
        #expect(running.appUpdateInProgress)
    }

    @Test func theRealWorkshopLogSaysOK() {
        var signals = SteamLogSignals()
        signals.readWorkshopLog(crlf(realWorkshopLog))
        #expect(signals.itemEvents["9000000119"]?.isOK == true)
        #expect(signals.itemEvents.count == 1)
    }
}

@Suite struct CarriageReturnTests {
    @Test func aLogWithCarriageReturnsIsReadLineByLine() {
        #expect(SteamLogSignals.lines(of: "a\r\nb\r\n\r\nc\nd\re").map(String.init) == ["a", "b", "c", "d", "e"])
        // The item's own lines, not the first and the last of the file glued together.
        var signals = SteamLogSignals()
        signals.readWorkshopLog("[2026-11-28 11:04:24] [AppID 431960] Download item 9000000119 requested by app\r\n[2026-11-28 11:04:24] [AppID 431960] Starting Workshop download job (requested item 9000000119 )\r\n")
        if case .started? = signals.itemEvents["9000000119"] {} else { Issue.record("a started download is expected: \(signals.itemEvents)") }
        signals.readWorkshopLog("[2026-11-28 11:04:28] [AppID 431960] Download item 9000000119 result : OK\r\n")
        #expect(signals.itemEvents["9000000119"]?.isOK == true)
        // Each line keeps its own stamp.
        var console = SteamLogSignals()
        console.readConsoleLog("[2026-11-17 23:44:10] something else\r\n" + realConsoleStart + "\r\n" + realConsoleEnd(someBase) + "\r\n")
        #expect(console.depotEvidence(forFolder: someBase).completedAt == SteamLogSignals.timestamp(of: "[2026-11-28 11:02:12] x"))
        #expect(console.depotEvidence(forFolder: someBase).startedAt == SteamLogSignals.timestamp(of: "[2026-11-28 11:01:47] x"))
    }

    @Test func theTailOfALogWithCarriageReturnsStartsAtALine() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.writeLog("console_log.txt", (1...2000).map { "[2026-11-28 11:00:00] line \($0)" }.joined(separator: "\r\n") + "\r\n")
        let gate = SteamGate(steamRoot: steam.root)
        let tail = try gate.readTail(try gate.location(in: gate.steamRoot, "logs/console_log.txt"), maximumBytes: 1000)
        #expect(tail.hasPrefix("[2026-11-28"))          // the cut line at the start was dropped
        #expect(tail.hasSuffix("line 2000\r\n"))
    }
}

@Suite struct DepotEndTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    func base(age: Double) -> SteamBridge.CompletenessInput {
        SteamBridge.CompletenessInput(kind: .baseDepot, hasProject: false, isBase: true, newestChange: now.addingTimeInterval(-age),
                                      partialFiles: [], totalBytes: 100, manifestPresent: false, manifestEntry: nil, itemEvent: nil,
                                      appUpdateStartedAt: nil, appUpdateInProgress: false, now: now)
    }

    @Test func aLoggedEndTakesTheBaseAfterTheShortQuietPeriod() {
        let policy = SteamBridge.Policy()
        var input = base(age: 120)
        input.depot.completionLogged = true
        input.depot.completedAt = input.newestChange            // the same second
        // What the real content log looked like while only the depot had been downloaded.
        input.appUpdateInProgress = true
        input.appUpdateStartedAt = now.addingTimeInterval(-150)
        let decision = SteamBridge.decide(input, policy: policy)
        #expect(decision.complete)
        #expect(decision.endSignal)
        #expect(decision.reasons.isEmpty)
        #expect(decision.notes.contains { $0.contains("console_log.txt") })

        // Still within the short quiet period: not yet.
        var fresh = base(age: 20)
        fresh.depot.completionLogged = true
        fresh.depot.completedAt = fresh.newestChange
        let early = SteamBridge.decide(fresh, policy: policy)
        #expect(early.complete == false)
        #expect(early.reasons.count == 1)
        #expect(early.reasons.first?.contains("changed 20 s ago") == true)

        // The stamp has whole seconds: an end written up to two seconds "before" the last change counts.
        input.depot.completedAt = input.newestChange.addingTimeInterval(-1.6)
        #expect(SteamBridge.decide(input, policy: policy).endSignal)
    }

    @Test func anEndOlderThanTheFolderIsNoEnd() {
        let policy = SteamBridge.Policy()
        var input = base(age: 120)
        input.depot.completionLogged = true
        input.depot.completedAt = input.newestChange.addingTimeInterval(-30)     // the folder changed after the line
        var decision = SteamBridge.decide(input, policy: policy)
        #expect(decision.complete == false)
        #expect(decision.endSignal == false)
        #expect(decision.reasons.first?.contains("no end of the download is logged") == true)
        // The old rule still holds for it: an hour without changes, provisional.
        input = base(age: 4000)
        input.depot.completionLogged = true
        input.depot.completedAt = input.newestChange.addingTimeInterval(-30)
        decision = SteamBridge.decide(input, policy: policy)
        #expect(decision.complete)
        #expect(decision.endSignal == false)
        // A line whose stamp could not be read is no end either.
        input = base(age: 120)
        input.depot.completionLogged = true
        input.depot.completedAt = nil
        #expect(SteamBridge.decide(input, policy: policy).endSignal == false)
    }

    @Test func aStartWithoutAnEndIsNeverTaken() {
        let policy = SteamBridge.Policy()
        var input = base(age: 120)
        input.depot.inProgress = true
        input.depot.startedAt = now.addingTimeInterval(-130)
        var decision = SteamBridge.decide(input, policy: policy)
        #expect(decision.complete == false)
        #expect(decision.reasons.first?.contains("has not logged its end yet") == true)

        // Hours later and nothing changed: Steam was closed or the download stalled. Not provisional either.
        input = base(age: 30_000)
        input.depot.inProgress = true
        input.depot.startedAt = now.addingTimeInterval(-30_100)
        decision = SteamBridge.decide(input, policy: policy)
        #expect(decision.complete == false)
        #expect(decision.endSignal == false)
        #expect(decision.reasons.first?.contains("never logged its end") == true)
        #expect(decision.reasons.first?.contains("download_depot 431960 431961") == true)

        // An end for this folder followed by a new start: the new download counts.
        input = base(age: 120)
        input.depot.completionLogged = true
        input.depot.completedAt = input.newestChange
        input.depot.inProgress = true
        input.depot.startedAt = now.addingTimeInterval(-60)
        decision = SteamBridge.decide(input, policy: policy)
        #expect(decision.complete == false)
        #expect(decision.endSignal == false)
    }

    @Test func aLoggedFailureIsNeverTaken() {
        let policy = SteamBridge.Policy()
        for age in [120.0, 30_000.0] {
            var input = base(age: age)
            input.depot.failure = "Manifest not available (No connection)"
            input.depot.failedAt = input.newestChange
            let decision = SteamBridge.decide(input, policy: policy)
            #expect(decision.complete == false, "age \(age)")
            #expect(decision.reasons.first?.contains("failed (Manifest not available (No connection))") == true)
        }
        // A folder that an earlier download completed and that the failed try did not touch stays good.
        var kept = base(age: 5000)
        kept.depot.completionLogged = true
        kept.depot.completedAt = kept.newestChange.addingTimeInterval(1)
        kept.depot.failure = "Manifest not available (No connection)"
        let decision = SteamBridge.decide(kept, policy: policy)
        #expect(decision.complete)
        #expect(decision.endSignal)
    }

    @Test func withoutAWordFromTheConsoleTheOldRulesHold() {
        let policy = SteamBridge.Policy()
        var decision = SteamBridge.decide(base(age: 120), policy: policy)
        #expect(decision.complete == false)
        #expect(decision.reasons == ["no end of the download is logged; waiting for 60 min without changes (2 min so far)"])
        decision = SteamBridge.decide(base(age: 3700), policy: policy)
        #expect(decision.complete)
        #expect(decision.endSignal == false)
        #expect(decision.notes.contains { $0.contains("as provisional") })
        // The end of an update in the content log, as before.
        var logged = base(age: 120)
        logged.appUpdateEndedAt = logged.newestChange.addingTimeInterval(1)
        decision = SteamBridge.decide(logged, policy: policy)
        #expect(decision.complete)
        #expect(decision.endSignal)
        #expect(decision.notes.contains { $0.contains("content_log.txt") })
    }

    @Test func aDepotItemTakesItsEndFromTheConsoleToo() {
        let policy = SteamBridge.Policy()
        var item = SteamBridge.CompletenessInput(kind: .depotItem, hasProject: true, isBase: false, newestChange: now.addingTimeInterval(-120),
                                                 partialFiles: [], totalBytes: 100, manifestPresent: false, manifestEntry: nil, itemEvent: nil,
                                                 appUpdateStartedAt: now.addingTimeInterval(-130), appUpdateInProgress: true, now: now)
        // The content log alone holds it back for the long quiet period.
        #expect(SteamBridge.decide(item, policy: policy).complete == false)
        item.depot.completionLogged = true
        item.depot.completedAt = item.newestChange
        let decision = SteamBridge.decide(item, policy: policy)
        #expect(decision.complete)
        #expect(decision.endSignal)
        // A Workshop item folder never takes a word from the console log.
        var workshop = item
        workshop.kind = .workshopItem
        workshop.appUpdateInProgress = false
        let other = SteamBridge.decide(workshop, policy: policy)
        #expect(other.complete)
        #expect(other.endSignal == false)
    }
}

@Suite struct RealDownloadScanTests {
    private func stamp(_ offset: Double) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date().addingTimeInterval(offset))
    }

    /// The layout of 2026-11-28: the base depot inside the client bundle, the item below the
    /// Steam root, and the three logs as Steam wrote them.
    private func realLayout(_ steam: FakeSteam, consoleEnd: Bool) -> URL {
        let depot = steam.makeBaseDepot(bundleInternal: true, logEnd: false)
        _ = makeSceneItem(at: steam.workshopFolder("9000000119"), title: "SouredAppleClouds")
        steam.writeManifest(installed: ["9000000119": 100])
        steam.writeLog("content_log.txt", "[\(stamp(-2))] AppID 431960 update started : download 0/377269744, store 0/0, reuse 0/0, delta 0/0, stage 0/826555680 \r\n")
        // Older lines first, so that a reader that takes the log for one line gets an old stamp.
        var console = "[2026-11-17 23:44:10] Loaded something that is not looked at\r\n[\(stamp(-2))] Downloading depot 431961 (6301 files, 359 MB) ... \r\n"
        if consoleEnd { console += realConsoleEnd(depot.path, stamp: stamp(1)) + "\r\n" }
        steam.writeLog("console_log.txt", console)
        steam.writeLog("workshop_log.txt", "[\(stamp(-3))] [AppID 431960] Download item 9000000119 requested by app\r\n[\(stamp(-3))] [AppID 431960] Starting Workshop download job (requested item 9000000119 )\r\n[\(stamp(1))] [AppID 431960] Download item 9000000119 result : OK\r\n")
        return depot
    }

    @Test func theBaseIsCompleteTwoMinutesAfterTheLoggedEnd() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        _ = realLayout(steam, consoleEnd: true)
        let scan = steam.bridge(later: 120).scan()
        let base = try #require(scan.downloads.first { $0.kind == .baseDepot })
        #expect(base.isComplete, "\(base.reasons)")
        #expect(base.endSignal)
        #expect(base.reasons.isEmpty)
        #expect(base.location.root.kind == .bundleInternal)
        let item = try #require(scan.downloads.first { $0.kind == .workshopItem })
        #expect(item.isComplete)
        #expect(scan.notes.allSatisfy { !$0.contains("could not be read") })
    }

    @Test func withoutTheLoggedEndTheBaseWaitsForGood() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        _ = realLayout(steam, consoleEnd: false)
        for later in [120.0, 30_000.0] {
            let scan = steam.bridge(later: later).scan()
            let base = try #require(scan.downloads.first { $0.kind == .baseDepot })
            #expect(base.isComplete == false, "later \(later)")
            #expect(base.endSignal == false)
            #expect(base.reasons.contains { $0.contains("console_log.txt") }, "\(base.reasons)")
        }
    }

    @Test func theImportTakesTheBaseForGoodAndNotProvisionally() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        _ = realLayout(steam, consoleEnd: true)
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge(later: 120))
        let (_, events) = importer.pass(requireStable: false)
        let base = try #require(events.first { $0.isBase })
        #expect(base.kind == .imported, "\(base.detail)")
        #expect(!base.detail.contains("provisional"))
        #expect(try store.baseProvisional() == nil)
        #expect(events.contains { $0.workshopID == "9000000119" && $0.kind == .imported })
    }
}

// The real base installation also holds `projects/templates/flag` and `…/gif`: templates of the
// editor, with a `template.json` and without a title or a preview.
@Suite struct EditorTemplateTests {
    private func addTemplate(to depot: URL, group: String = "templates", name: String = "flag") {
        let folder = depot.appendingPathComponent("projects/\(group)/\(name)")
        write(#"{"file":"scene.json","templateoptions":[{"type":"replacetexture","name":"Flag image","destination":"materials/flag.png"}]}"#,
              to: folder.appendingPathComponent("project.json"))
        write("{}", to: folder.appendingPathComponent("template.json"))
        write(#"{"objects":[]}"#, to: folder.appendingPathComponent("scene.json"))
    }

    @Test func templatesOfTheEditorAreNoWallpapers() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let depot = steam.makeBaseDepot()
        addTemplate(to: depot)
        addTemplate(to: depot, group: "extras", name: "marked")            // marked by its template.json alone
        makeVideoItem(at: depot.appendingPathComponent("projects/extras/clip"), title: "Extra")
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        let events = importer.pass(requireStable: false).events
        #expect(events.first?.kind == .imported, "\(events.first?.detail ?? "")")
        #expect(events.first?.result?.stockItems == 3)
        #expect(try store.item(key: "stock-sunset") != nil)
        #expect(try store.item(key: "stock-waves") != nil)
        #expect(try store.item(key: "stock-extras-clip")?.title == "Extra")
        #expect(try store.item(key: "stock-templates-flag") == nil)
        #expect(try store.item(key: "stock-extras-marked") == nil)
        // The files of the template are part of the copy all the same.
        #expect(exists(store.paths.baseProjects.appendingPathComponent("templates/flag/template.json")))
    }

    @Test func aTemplateThatAnEarlierVersionListedIsDropped() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let depot = steam.makeBaseDepot()
        makeVideoItem(at: depot.appendingPathComponent("projects/extras/clip"), title: "Extra")
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        _ = importer.pass(requireStable: false)
        #expect(try store.item(key: "stock-extras-clip") != nil)
        #expect(try store.addFavourite(key: "stock-extras-clip"))
        // The library's copy turns out to be a template (as if an earlier version had listed it).
        write("{}", to: store.paths.baseProjects.appendingPathComponent("extras/clip/template.json"))
        try store.rescan()
        #expect(try store.item(key: "stock-extras-clip") == nil)
        #expect(try store.favourites().contains { $0.key == "stock-extras-clip" } == false)
        #expect(try store.item(key: "stock-sunset") != nil)
        var query = ItemQuery()
        query.text = "Extra"
        #expect(try store.search(query).isEmpty)
    }
}
