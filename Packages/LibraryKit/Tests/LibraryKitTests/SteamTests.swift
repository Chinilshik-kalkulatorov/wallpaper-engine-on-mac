import Foundation
import Testing
@testable import LibraryKit

@Suite struct VDFTests {
    @Test func nestedBlocksEscapesAndCommentsAreRead() throws {
        let text = """
            // a comment
            "Root"
            {
            \t"plain"\t\t"value"
            \t"escaped"\t\t"C:\\\\Games\\\\Steam \\"x\\""
            \tbare token
            \t"inner" { "a" "1" "a" "2" } // trailing
            \t"conditional" "yes" [$OSX]
            }
            """
        let root = try VDF.parse(text)
        let node = try #require(root["root"])
        #expect(node["plain"]?.stringValue == "value")
        #expect(node["escaped"]?.stringValue == "C:\\Games\\Steam \"x\"")
        #expect(node["bare"]?.stringValue == "token")
        #expect(node["INNER"]?.pairs.map(\.value.stringValue) == ["1", "2"])
        #expect(node["conditional"]?.stringValue == "yes")
        #expect(node["absent"] == nil)
    }

    @Test(arguments: ["\"a\" {", "\"a\" \"unterminated", "}", "\"a\" { \"b\" }", "{ \"a\" \"b\" }", "\"lonely\""])
    func malformedTextIsAnError(_ text: String) {
        #expect(libraryError { _ = try VDF.parse(text) }?.kind == "invalid")
    }

    @Test func deepNestingIsRefused() {
        let text = String(repeating: "\"a\" { ", count: 200) + String(repeating: "} ", count: 200)
        #expect(libraryError { _ = try VDF.parse(text) }?.kind == "invalid")
        #expect((try? VDF.parse("")) == .object([]))
    }

    @Test func libraryFoldersAreReadInBothLayouts() throws {
        let current = try VDF.parse("""
            "libraryfolders" { "0" { "path" "/Users/x/Library/Application Support/Steam" "apps" { "228980" "1" } }
                               "1" { "path" "/Volumes/Games/SteamLibrary" } "contentstatsid" "5" }
            """)
        #expect(SteamLibraryFolders.paths(from: current) == ["/Users/x/Library/Application Support/Steam", "/Volumes/Games/SteamLibrary"])
        let old = try VDF.parse("\"LibraryFolders\" { \"TimeNextStatsReport\" \"1\" \"1\" \"/Volumes/Old\" \"2\" \"/Volumes/Older\" }")
        #expect(SteamLibraryFolders.paths(from: old) == ["/Volumes/Old", "/Volumes/Older"])
    }

    @Test func theWorkshopManifestGivesTheInstalledItems() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.writeManifest(installed: ["111": 5000, "222": 7])
        let text = try #require(readText(steam.root.appendingPathComponent("steamapps/workshop/appworkshop_431960.acf")))
        let manifest = WorkshopManifest(root: try VDF.parse(text))
        #expect(manifest.appID == "431960")
        #expect(manifest.needsDownload == false)
        #expect(manifest.installed.keys.sorted() == ["111", "222"])
        #expect(manifest.installed["111"]?.size == 5000)
        #expect(manifest.installed["111"]?.manifest == "123")
        // The subscribing account in the file is not part of what is kept.
        #expect(!JSONText.encode(manifest).contains("99999999"))
    }
}

@Suite struct SteamGateTests {
    @Test func onlyTheAllowListBecomesALocation() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let gate = SteamGate(steamRoot: steam.root)
        let root = gate.steamRoot
        let bundle = try #require(gate.roots.first { $0.kind == .bundleInternal })

        #expect(try gate.location(in: root, "steamapps/libraryfolders.vdf").rule == .libraryFolders)
        #expect(try gate.location(in: root, "steamapps/workshop/appworkshop_431960.acf").rule == .workshopManifest)
        #expect(try gate.location(in: root, "steamapps/workshop/content/431960").rule == .workshopContent)
        #expect(try gate.location(in: root, "steamapps/workshop/content/431960/123/scene.pkg").rule == .workshopContent)
        #expect(try gate.location(in: root, "steamapps/content/app_431960/depot_431961/assets").rule == .depotContent)
        #expect(try gate.location(in: root, "logs/content_log.txt").rule == .downloadLog)
        #expect(try gate.location(in: root, "logs/workshop_log.txt").rule == .downloadLog)
        #expect(try gate.location(in: root, "logs/console_log.txt").rule == .downloadLog)
        #expect(try gate.location(in: bundle, "steamapps/workshop/content/431960/5").rule == .workshopContent)
        #expect(try gate.location(in: bundle, "steamapps/content/app_431960/item_5").isContentEntry)

        for forbidden in [
            "config/config.vdf", "config/loginusers.vdf", "config/localconfig.vdf", "local.vdf", "registry.vdf",
            "appcache/appinfo.vdf", "appcache/licensecache", "config/htmlcache/Default/Cookies", "userdata",
            "steamapps", "steamapps/workshop", "steamapps/workshop/content", "steamapps/workshop/content/431961/1",
            "steamapps/workshop/appworkshop_480.acf", "steamapps/appmanifest_480.acf", "steamapps/content/app_480/depot_481",
            "steamapps/common", "steamapps/common/other_game", "steamapps/common/wallpaper_engine_2",
            "logs/console_log.previous.txt", "logs/connection_log.txt", "",
            "steamapps/workshop/content/431960/../../../../config/config.vdf",
            "steamapps/workshop/content/431960/./x", "steamapps/../config/config.vdf",
            "steamapps/workshop/downloads", "steamapps/workshop/downloads/480/5", "steamapps/workshop/temp/431960/5",
            "steamapps/common/wallpaper_engine/../../../config/config.vdf",
        ] {
            #expect(libraryError { _ = try gate.location(in: root, forbidden) }?.kind == "steamAccessDenied", "\(forbidden)")
        }
        // The library folders file and the logs exist only below the Steam root.
        #expect(libraryError { _ = try gate.location(in: bundle, "steamapps/libraryfolders.vdf") }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.location(in: bundle, "logs/content_log.txt") }?.kind == "steamAccessDenied")
        // A root the gate does not know is not a Steam folder for it.
        let foreign = SteamGate.Root(path: "/tmp", kind: .steamRoot)
        #expect(libraryError { _ = try gate.location(in: foreign, "steamapps/libraryfolders.vdf") }?.kind == "steamAccessDenied")
    }

    @Test func readingIsTiedToTheRule() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        steam.writeLibraryFolders()
        steam.writeLog("workshop_log.txt", (1...2000).map { "[2026-11-18 03:00:00] line \($0)" }.joined(separator: "\n") + "\n")
        makeVideoItem(at: steam.workshopFolder("77"))
        let gate = SteamGate(steamRoot: steam.root)
        let root = gate.steamRoot

        let folders = try gate.location(in: root, "steamapps/libraryfolders.vdf")
        #expect(try gate.readText(folders).contains("libraryfolders"))
        let log = try gate.location(in: root, "logs/workshop_log.txt")
        let tail = try gate.readTail(log, maximumBytes: 1000)
        #expect(tail.hasSuffix("line 2000\n"))
        #expect(tail.hasPrefix("[2026-11-18"))          // the cut line at the start was dropped
        #expect(tail.utf8.count < 1000)
        #expect(libraryError { _ = try gate.readText(log) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.readTail(folders) }?.kind == "steamAccessDenied")

        let content = try gate.location(in: root, "steamapps/workshop/content/431960")
        #expect(try gate.children(of: content).map(\.name) == ["77"])
        #expect(libraryError { _ = try gate.children(of: folders) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.readText(content) }?.kind == "steamAccessDenied")
        let item = try gate.child(of: content, named: "77")
        #expect(try gate.contentFolderURL(item).lastPathComponent == "77")
        #expect(libraryError { _ = try gate.contentFolderURL(content) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.contentFolderURL(folders) }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.child(of: content, named: "..") }?.kind == "steamAccessDenied")
        #expect(libraryError { _ = try gate.child(of: content, named: "a/b") }?.kind == "steamAccessDenied")
        #expect(gate.entryKind(item) == .directory)
        #expect(gate.entryKind(try gate.location(in: root, "logs/content_log.txt")) == .absent)
    }

    @Test func aLinkPlantedUnderAnAllowedNameIsNotFollowed() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        try FileManager.default.createSymbolicLink(atPath: steam.root.appendingPathComponent("steamapps/libraryfolders.vdf").path,
                                                   withDestinationPath: steam.root.appendingPathComponent("config/config.vdf").path)
        try FileManager.default.createDirectory(at: steam.root.appendingPathComponent("logs"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: steam.root.appendingPathComponent("logs/content_log.txt").path,
                                                   withDestinationPath: steam.root.appendingPathComponent("local.vdf").path)
        var gate = SteamGate(steamRoot: steam.root)
        let folders = try gate.location(in: gate.steamRoot, "steamapps/libraryfolders.vdf")
        #expect(gate.entryKind(folders) == .symlink)
        #expect(libraryError { _ = try gate.readText(folders) } != nil)
        #expect(libraryError { _ = try gate.readTail(try gate.location(in: gate.steamRoot, "logs/content_log.txt")) } != nil)
        let notes = gate.addLibraryFolders()
        #expect(notes.contains { $0.contains("not a regular file") })
        #expect(gate.roots.count == 2)
        // The whole bridge runs over such a tree without reading through the links.
        let scan = SteamBridge(steamRoot: steam.root).scan()
        #expect(scan.downloads.isEmpty)
        #expect(!"\(scan.notes)".contains("TOKEN"))
    }

    @Test func pathsAreClassifiedByWhereTheyReallyLead() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("77"))
        let gate = SteamGate(steamRoot: steam.root)
        #expect(gate.classify(scratch.sub("elsewhere")) == .outside)
        #expect(gate.classify(scratch.url) == .outside)
        if case .allowed(let location) = gate.classify(steam.workshopFolder("77")) {
            #expect(location.rule == .workshopContent)
            #expect(location.isContentEntry)
        } else {
            Issue.record("the item folder should be allowed")
        }
        if case .allowed(let location) = gate.classify(steam.workshopFolder("9", bundleInternal: true)) {
            #expect(location.root.kind == .bundleInternal)
        } else {
            Issue.record("the folder inside the bundle should be allowed")
        }
        for denied in ["config/config.vdf", "config", "steamapps", "userdata/1/config", "Steam.AppBundle/Steam/Contents/MacOS/steamclient.dylib", ""] {
            let url = denied.isEmpty ? steam.root : steam.root.appendingPathComponent(denied)
            if case .denied = gate.classify(url) {} else { Issue.record("\(denied) should be denied") }
        }
        // Another spelling of the same folder on a volume that ignores case.
        if case .denied = gate.classify(URL(fileURLWithPath: steam.root.path.uppercased() + "/config/config.vdf")) {} else {
            Issue.record("the upper-case spelling should be denied as well")
        }
        // A link from outside into the Steam folder is judged by its target.
        let link = scratch.url.appendingPathComponent("innocent")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: steam.root.appendingPathComponent("config").path)
        if case .denied = gate.classify(link.appendingPathComponent("config.vdf")) {} else { Issue.record("a link into the Steam folder should be denied") }
        #expect(libraryError { try gate.requireOutside(steam.workshopFolder("77"), what: "output") }?.kind == "steamAccessDenied")
        try gate.requireOutside(scratch.sub("out"), what: "output")
        // The real Steam folder of this account is guarded even when the gate looks at another root.
        if case .denied = gate.classify(SteamGate.defaultSteamRoot.appendingPathComponent("config/driftglass-test-no-such-file")) {} else {
            Issue.record("the real Steam folder should be guarded")
        }
    }

    @Test func anImportSourceInsideSteamMustBeAContentFolder() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("77"))
        // An item-shaped folder in a place of the Steam folder that is not on the list.
        makeVideoItem(at: steam.root.appendingPathComponent("userdata/123456"))
        makeVideoItem(at: steam.root.appendingPathComponent("steamapps/workshop/content/480/55"))
        let store = try makeStore(scratch, options: steam.storeOptions())
        #expect(libraryError { try store.importItem(from: steam.root.appendingPathComponent("userdata/123456")) }?.kind == "steamAccessDenied")
        #expect(libraryError { try store.importItem(from: steam.root.appendingPathComponent("steamapps/workshop/content/480/55")) }?.kind == "steamAccessDenied")
        #expect(libraryError { try store.importItem(from: steam.root.appendingPathComponent("config")) }?.kind == "steamAccessDenied")
        // A file inside an item is not an item folder either.
        #expect(libraryError { try store.importItem(from: steam.workshopFolder("77").appendingPathComponent("sub")) }?.kind == "steamAccessDenied")
        #expect(try store.importItem(from: steam.workshopFolder("77")).key == "77")
        #expect(try store.search().count == 1)
    }

    @Test func theSourcesOfThisPackageNameSteamPathsInOnePlaceOnly() throws {
        // A structural check: outside the gate and the bridge, no source file spells a path
        // inside a Steam folder, so every such path has to come from the gate.
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        // WindowsLayout.swift names the folders of a Windows copy (increment 9) and opens
        // nothing; `theWindowsLayoutOpensNothing` checks that.
        // SteamRowGate.swift is the write gate (amendment of 2026-12-02); `SteamRowTests` checks
        // that its two paths are spelled nowhere else.
        let allowed: Set<String> = ["SteamGate.swift", "SteamBridge.swift", "WindowsLayout.swift", "SteamRowGate.swift"]
        var checked = 0
        for target in ["LibraryKit", "LibraryCLI", "driftglass-library", "driftglass-steamrow"] {
            let folder = sources.appendingPathComponent(target)
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") && !allowed.contains(name) {
                let text = try #require(readText(folder.appendingPathComponent(name)))
                checked += 1
                for needle in ["Application Support/Steam", "\"steamapps", "steamapps/", "libraryfolders.vdf\"", "config.vdf", "loginusers", "localconfig", "licensecache", "htmlcache", "\"logs/"] {
                    #expect(!text.contains(needle), "\(name) contains \(needle)")
                }
            }
        }
        #expect(checked >= 12)
    }
}

@Suite struct SteamLogTests {
    @Test func theLastEventPerItemIsKept() {
        var signals = SteamLogSignals()
        signals.readWorkshopLog("""
            [2026-11-18 03:10:00] [AppID 431960] Starting Workshop download job (requested item 111 )
            [2026-11-18 03:10:09] [AppID 431960] Download item 111 result : OK
            [2026-11-18 03:11:00] [AppID 431960] Starting Workshop download job (requested item 222 )
            [2026-11-18 03:12:00] [AppID 431960] Starting Workshop download job (requested item 333 )
            [2026-11-18 03:12:30] [AppID 431960] Download item 333 result : No subscription
            [2026-11-18 03:13:00] [AppID 480] Download item 444 result : OK
            garbage line without anything
            [2026-11-18 03:14:00] [AppID 431960] Download item notanumber result : OK
            """)
        #expect(signals.itemEvents["111"]?.isOK == true)
        if case .started(let at)? = signals.itemEvents["222"] { #expect(at != nil) } else { Issue.record("222 should be started") }
        if case .finished(let result, _)? = signals.itemEvents["333"] { #expect(result == "No subscription") } else { Issue.record("333 should be finished") }
        #expect(signals.itemEvents["444"] == nil)
        #expect(signals.itemEvents.count == 3)
    }

    @Test func anAppUpdateIsInProgressUntilItsEndIsLogged() {
        var signals = SteamLogSignals()
        signals.readContentLog("""
            [2026-11-18 03:00:00] AppID 431960 state changed : Update Required,
            [2026-11-18 03:00:01] AppID 431960 update started : download 0/377269744, store 0/0
            [2026-11-18 03:00:02] AppID 480 finished update, 1 mounted depots (BuildID 1)
            """)
        #expect(signals.appUpdateInProgress)
        #expect(signals.appUpdateStartedAt != nil)
        signals.readContentLog("[2026-11-18 03:05:00] AppID 431960 finished update, 1 mounted depots (BuildID 2)\n")
        #expect(signals.appUpdateInProgress == false)
        signals.readContentLog("[2026-11-18 03:06:00] AppID 431960 update started : x\n[2026-11-18 03:06:05] AppID 431960 update canceled : Invalid platform (x)\n")
        #expect(signals.appUpdateInProgress == false)
        #expect(SteamLogSignals.timestamp(of: "no stamp") == nil)
        #expect(SteamLogSignals.timestamp(of: "[2026-13-99] x") == nil)
    }
}

@Suite struct CompletenessTests {
    func input(_ kind: SteamDownload.Kind = .workshopItem, age: Double = 300) -> SteamBridge.CompletenessInput {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        return SteamBridge.CompletenessInput(kind: kind, hasProject: true, isBase: kind == .baseDepot, newestChange: now.addingTimeInterval(-age),
                                             partialFiles: [], totalBytes: 100, manifestPresent: false, manifestEntry: nil, itemEvent: nil,
                                             appUpdateStartedAt: nil, appUpdateInProgress: false, now: now)
    }

    @Test func aQuietFolderWithAProjectIsComplete() {
        let decision = SteamBridge.decide(input(), policy: SteamBridge.Policy())
        #expect(decision.complete)
        #expect(decision.reasons.isEmpty)
    }

    @Test func recentChangesAndMissingProjectsBlock() {
        let policy = SteamBridge.Policy()
        var recent = input(age: 5)
        #expect(SteamBridge.decide(recent, policy: policy).complete == false)
        #expect(SteamBridge.decide(recent, policy: policy).reasons.first?.contains("changed 5 s ago") == true)
        recent = input(age: 100_000)
        recent.hasProject = false
        #expect(SteamBridge.decide(recent, policy: policy).reasons == ["no project.json yet"])
        var base = input(.baseDepot, age: 100_000)
        base.isBase = false
        #expect(SteamBridge.decide(base, policy: policy).reasons == ["assets/shaders is not there yet"])
        var item = input(.depotItem)
        item.hasProject = true
        #expect(SteamBridge.decide(item, policy: policy).complete)
    }

    @Test func softSignalsBlockUntilTheLongQuietPeriod() {
        let policy = SteamBridge.Policy()
        var partial = input(age: 300)
        partial.partialFiles = ["scene.pkg.tmp"]
        #expect(SteamBridge.decide(partial, policy: policy).complete == false)
        partial = input(age: 1000)
        partial.partialFiles = ["scene.pkg.tmp"]
        let accepted = SteamBridge.decide(partial, policy: policy)
        #expect(accepted.complete)
        #expect(accepted.notes.contains { $0.contains("accepted after") })

        var unlisted = input(age: 300)
        unlisted.manifestPresent = true
        #expect(SteamBridge.decide(unlisted, policy: policy).reasons.first?.contains("does not list") == true)
        unlisted.manifestEntry = WorkshopManifest.Installed(size: 100, timeUpdated: 1, manifest: "1")
        #expect(SteamBridge.decide(unlisted, policy: policy).complete)
        unlisted.manifestEntry = WorkshopManifest.Installed(size: 999, timeUpdated: 1, manifest: "1")
        #expect(SteamBridge.decide(unlisted, policy: policy).notes.contains { $0.contains("999") })

        // A logged OK stands in for a manifest that does not list the item.
        var logged = input(age: 300)
        logged.manifestPresent = true
        logged.itemEvent = .finished(result: "OK", at: logged.now.addingTimeInterval(-200))
        #expect(SteamBridge.decide(logged, policy: policy).complete)

        var started = input(age: 300)
        started.itemEvent = .started(at: started.now.addingTimeInterval(-250))
        #expect(SteamBridge.decide(started, policy: policy).complete == false)
        started.itemEvent = .started(at: started.now.addingTimeInterval(-100_000))    // an old line says nothing
        #expect(SteamBridge.decide(started, policy: policy).complete)

        var failed = input(age: 300)
        failed.itemEvent = .finished(result: "Failure", at: failed.now.addingTimeInterval(-100))
        #expect(SteamBridge.decide(failed, policy: policy).reasons.first?.contains("Failure") == true)

        var updating = input(.baseDepot, age: 300)
        updating.appUpdateInProgress = true
        updating.appUpdateStartedAt = updating.now.addingTimeInterval(-400)
        #expect(SteamBridge.decide(updating, policy: policy).complete == false)
        // The app log says nothing about a Workshop item.
        var item = input(.workshopItem, age: 300)
        item.appUpdateInProgress = true
        #expect(SteamBridge.decide(item, policy: policy).complete)
    }
}

@Suite struct SteamBridgeTests {
    @Test func aMissingSteamFolderIsReportedNotAnError() {
        let scratch = Scratch()
        defer { scratch.remove() }
        let scan = SteamBridge(steamRoot: scratch.sub("no-steam-here")).scan()
        #expect(scan.steamRootExists == false)
        #expect(scan.downloads.isEmpty)
        #expect(scan.notes.contains { $0.contains("does not exist") })
    }

    @Test func downloadsAreFoundInEveryPlaceTheyCanLand() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        let external = scratch.sub("ExternalLibrary")
        steam.writeLibraryFolders([external, scratch.sub("NotConnected")])
        makeVideoItem(at: steam.workshopFolder("101"))
        makeSceneItem(at: steam.depotItemFolder("102"))
        makeVideoItem(at: steam.workshopFolder("103", bundleInternal: true))
        makeVideoItem(at: steam.depotItemFolder("104", bundleInternal: true))
        makeVideoItem(at: steam.workshopFolder("105", base: external))
        steam.makeBaseDepot(bundleInternal: true)
        // Things that are not downloads of this app.
        write("x", to: steam.root.appendingPathComponent("steamapps/workshop/content/431960/readme.txt"))
        makeVideoItem(at: steam.root.appendingPathComponent("steamapps/workshop/content/431960/not-an-id"))
        makeVideoItem(at: steam.root.appendingPathComponent("steamapps/content/app_431960/depot_431962"))
        makeVideoItem(at: steam.root.appendingPathComponent("steamapps/workshop/content/480/999"))
        try FileManager.default.createSymbolicLink(atPath: steam.workshopFolder("106").path, withDestinationPath: scratch.sub("elsewhere").path)

        let bridge = steam.bridge()
        #expect(bridge.gate.roots.map(\.kind) == [.steamRoot, .bundleInternal, .libraryFolder])
        let scan = bridge.scan()
        #expect(scan.steamRootExists)
        let byID = Dictionary(uniqueKeysWithValues: scan.downloads.compactMap { download in download.workshopID.map { ($0, download) } })
        #expect(byID.keys.sorted() == ["101", "102", "103", "104", "105"])
        #expect(byID["101"]?.kind == .workshopItem)
        #expect(byID["102"]?.kind == .depotItem)
        #expect(byID["103"]?.location.root.kind == .bundleInternal)
        #expect(byID["104"]?.kind == .depotItem)
        #expect(byID["105"]?.location.root.kind == .libraryFolder)
        #expect(scan.downloads.allSatisfy { $0.isComplete })
        let base = try #require(scan.downloads.first { $0.kind == .baseDepot })
        #expect(base.isBase)
        #expect(base.location.root.kind == .bundleInternal)
        #expect(scan.notes.contains { $0.contains("readme.txt") || $0.contains("not-an-id") })
        #expect(scan.notes.contains { $0.contains("depot_431962") })
        #expect(scan.notes.contains { $0.contains("106") && $0.contains("symbolic link") })
        #expect(scan.notes.contains { $0.contains("NotConnected") })
        #expect(!scan.downloads.contains { $0.location.path.contains("/480/") })
        #expect(scan.roots.first { $0.kind == .steamRoot }?.hasWorkshopContent == true)
        // The JSON form carries paths, not the token files.
        #expect(!JSONText.encode(scan).contains("TOKEN"))
    }

    @Test func halfFinishedDownloadsWait() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("201"))                                   // done, listed in the manifest
        write(Data(count: 100), to: steam.workshopFolder("202").appendingPathComponent("scene.pkg"))   // no project.json yet
        makeVideoItem(at: steam.workshopFolder("203"))
        write("partial", to: steam.workshopFolder("203").appendingPathComponent("clip.mp4.tmp"))
        makeVideoItem(at: steam.workshopFolder("204"))                                   // not in the manifest
        makeVideoItem(at: steam.workshopFolder("205"))                                   // log: started, no result
        makeVideoItem(at: steam.workshopFolder("206"))                                   // log: OK, not in the manifest
        steam.makeBaseDepot(withShaders: false)
        steam.writeManifest(installed: ["201": 1, "203": 1, "205": 1])
        let stamp = { (offset: Double) -> String in
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter.string(from: Date().addingTimeInterval(offset))
        }
        steam.writeLog("workshop_log.txt", """
            [\(stamp(-30))] [AppID 431960] Starting Workshop download job (requested item 205 )
            [\(stamp(-20))] [AppID 431960] Download item 206 result : OK

            """)
        let scan = steam.bridge(later: 120).scan()
        func download(_ id: String) -> SteamDownload? { scan.downloads.first { $0.workshopID == id } }
        #expect(download("201")?.isComplete == true)
        #expect(download("202")?.reasons.first == "no project.json yet")
        #expect(download("203")?.isComplete == false)
        #expect(download("203")?.reasons.first?.contains("clip.mp4.tmp") == true)
        #expect(download("204")?.reasons.first?.contains("does not list") == true)
        #expect(download("205")?.reasons.first?.contains("no result is logged") == true)
        #expect(download("206")?.isComplete == true)
        let base = try #require(scan.downloads.first { $0.kind == .baseDepot })
        #expect(base.reasons == ["assets/shaders is not there yet"])

        // Looked at right away, even the finished one waits for the quiet period.
        let early = steam.bridge(later: 0).scan()
        #expect(early.downloads.first { $0.workshopID == "201" }?.isComplete == false)
        // After the long quiet period the soft doubts are dropped; a missing project.json never is.
        let late = steam.bridge(later: 100_000).scan()
        #expect(late.downloads.first { $0.workshopID == "203" }?.isComplete == true)
        #expect(late.downloads.first { $0.workshopID == "204" }?.isComplete == true)
        #expect(late.downloads.first { $0.workshopID == "202" }?.isComplete == false)
    }

    @Test func ofTwoCopiesOfAnItemTheNewerOneCounts() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("301"), title: "Old copy")
        age(steam.workshopFolder("301"), seconds: 5000)
        makeVideoItem(at: steam.depotItemFolder("301"), title: "New copy")
        let scan = steam.bridge().scan()
        let copies = scan.downloads.filter { $0.workshopID == "301" }
        #expect(copies.count == 2)
        #expect(copies.filter(\.isComplete).map(\.kind) == [.depotItem])
        #expect(copies.first { !$0.isComplete }?.reasons.last?.contains("newer") == true)
    }
}

@Suite struct SteamImportTests {
    @Test func completeDownloadsAreImportedAndTheRestWaits() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("401"), title: "Ready")
        makeSceneItem(at: steam.depotItemFolder("402", bundleInternal: true), title: "Ready scene")
        write(Data(count: 10), to: steam.workshopFolder("403").appendingPathComponent("scene.pkg"))
        let depot = steam.makeBaseDepot()
        let steamBefore = try FileTree.snapshot(root: steam.root.path)
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        let (scan, events) = importer.pass(requireStable: false)
        #expect(scan.downloads.count == 4)
        #expect(events.first?.isBase == true)       // the base goes first
        #expect(events.filter { $0.kind == .imported }.count == 3)
        let waiting = try #require(events.first { $0.kind == .waiting })
        #expect(waiting.workshopID == "403")
        #expect(waiting.detail == "no project.json yet")
        #expect(try store.item(key: "401")?.title == "Ready")
        #expect(try store.item(key: "401")?.sourcePath == PathTools.canonical(steam.workshopFolder("401")))
        // The scene was imported after the base, so it was scanned with the assets.
        #expect(try store.item(key: "402")?.scanSummary?.scene?.scannedWithAssets == true)
        #expect(try store.item(key: "403") == nil)
        #expect(try store.status().basePresent)
        #expect(try store.item(key: "stock-sunset") != nil)
        // Nothing in the Steam tree was created, changed or removed.
        #expect(try FileTree.snapshot(root: steam.root.path) == steamBefore)
        #expect(exists(depot.appendingPathComponent("bin/wallpaper32.exe")))

        // A second pass has nothing to do.
        let second = importer.pass(requireStable: false).events
        #expect(second.filter { $0.kind == .unchanged }.count == 3)
        #expect(second.filter { $0.kind == .imported || $0.kind == .replaced }.isEmpty)

        // Steam updates an item: it shows as changed and replaces our copy.
        makeVideoItem(at: steam.workshopFolder("401"), title: "Ready, updated", payloadBytes: 5000)
        var changedScan = steam.bridge().scan()
        try store.annotate(&changedScan)
        #expect(changedScan.downloads.first { $0.workshopID == "401" }?.libraryState == .changed)
        #expect(changedScan.downloads.first { $0.workshopID == "402" }?.libraryState == .imported)
        #expect(changedScan.downloads.first { $0.workshopID == "403" }?.libraryState == .new)
        let third = importer.pass(requireStable: false).events
        #expect(third.first { $0.workshopID == "401" }?.kind == .replaced)
        #expect(try store.item(key: "401")?.title == "Ready, updated")
    }

    @Test func whatTheOwnerRemovedIsNotImportedAgainUnlessNamed() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("501"))
        makeVideoItem(at: steam.workshopFolder("502"))
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge())
        _ = importer.pass(requireStable: false)
        try store.remove(key: "501")
        let events = importer.pass(requireStable: false).events
        #expect(events.first { $0.workshopID == "501" }?.kind == .skipped)
        #expect(try store.item(key: "501")?.filesPresent == false)
        // Named by id, it comes back.
        let named = importer.pass(requireStable: false, onlyIDs: ["501"]).events
        #expect(named.map(\.kind) == [.imported])
        #expect(try store.item(key: "501")?.filesPresent == true)
        // Restricting a pass to ids leaves the others alone.
        #expect(named.allSatisfy { $0.workshopID == "501" })
    }

    @Test func theWatchImportsOnlyWhatLookedTheSameTwice() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("601"))
        makeVideoItem(at: steam.workshopFolder("602"))
        let store = try makeStore(scratch, options: steam.storeOptions())
        var importer = SteamImporter(store: store, bridge: steam.bridge())

        let first = importer.pass(requireStable: true, repeatWaiting: false).events
        #expect(first.count == 2)
        #expect(first.allSatisfy { $0.kind == .waiting })
        #expect(try store.search().isEmpty)

        // One of them is still being written between the two looks.
        write(Data(repeating: 1, count: 6000), to: steam.workshopFolder("602").appendingPathComponent("clip.mp4"))
        let second = importer.pass(requireStable: true, repeatWaiting: false).events
        #expect(second.first { $0.workshopID == "601" }?.kind == .imported)
        #expect(!second.contains { $0.workshopID == "602" && $0.kind == .imported })
        #expect(try store.item(key: "602") == nil)

        let third = importer.pass(requireStable: true, repeatWaiting: false).events
        #expect(third.map(\.workshopID) == ["602"])
        #expect(third.first?.kind == .imported)
        // Nothing new: a quiet watch says nothing.
        #expect(importer.pass(requireStable: true, repeatWaiting: false).events.isEmpty)
    }

    @Test func aFullDiskStopsTheImportWithTheMissingAmount() throws {
        let scratch = Scratch()
        defer { scratch.remove() }
        let steam = FakeSteam(in: scratch)
        makeVideoItem(at: steam.workshopFolder("701"), payloadBytes: 200_000)
        let store = try makeStore(scratch, options: steam.storeOptions(free: 5 * ByteCount.gibibyte + 50_000, floor: 5 * ByteCount.gibibyte))
        var options = ImportOptions()
        options.allowClone = false
        var importer = SteamImporter(store: store, bridge: steam.bridge(), importOptions: options)
        let events = importer.pass(requireStable: false).events
        #expect(events.map(\.kind) == [.failed])
        #expect((events.first?.missingBytes ?? 0) > 150_000)
        #expect(events.first?.detail.contains("is missing") == true)
        #expect(try store.item(key: "701") == nil)
    }
}
