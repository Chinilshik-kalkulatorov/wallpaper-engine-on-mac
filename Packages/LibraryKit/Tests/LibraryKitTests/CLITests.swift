import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

/// Runs `driftglass-library` in-process against a scratch library and a fake Steam tree.
struct Harness {
    let scratch = Scratch("cli")
    let steam: FakeSteam
    var environment = LibraryCLI.Environment()

    init() {
        steam = FakeSteam(in: scratch)
        environment.libraryRoot = scratch.sub("library")
        environment.steamRoot = steam.root
        environment.storeOptions = steam.storeOptions(free: 500 * ByteCount.gibibyte)
        // The files of the fake Steam tree were written a moment ago; look at them two minutes later.
        environment.now = { Date().addingTimeInterval(120) }
        environment.sleep = { _ in }
    }

    func run(_ arguments: String...) async -> LibraryCLI.Result {
        await LibraryCLI.run(arguments, environment: environment)
    }

    func run(_ arguments: [String]) async -> LibraryCLI.Result {
        await LibraryCLI.run(arguments, environment: environment)
    }

    /// Runs with `--json` and parses what was printed.
    func json(_ arguments: String...) async throws -> Any {
        let result = await LibraryCLI.run(["--json"] + arguments, environment: environment)
        return try JSONSerialization.jsonObject(with: Data(result.output.utf8), options: [.fragmentsAllowed])
    }

    func file(_ name: String, _ text: String) -> String {
        let url = scratch.url.appendingPathComponent("input/\(name)")
        write(text, to: url)
        return url.path
    }
}

func dictionary(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
func array(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

@Suite struct CommandLineTests {
    @Test func wrongUsageIsSixtyFour() async {
        let harness = Harness()
        defer { harness.scratch.remove() }
        for arguments in [[], ["frobnicate"], ["status", "extra"], ["list", "--no-such-option"], ["--library"], ["search"], ["steam"], ["steam", "dance"],
                          ["wanted", "plan", "--order", "random"], ["settings", "set"], ["list", "--kind", "movie"], ["--min-free-gib", "lots", "status"],
                          ["list", "--present", "--missing"], ["metadata", "refresh", "12x"], ["steam", "import", "abc"], ["wanted", "import"]] {
            let result = await harness.run(arguments)
            #expect(result.exitCode == LibraryCLI.exitUsage, "\(arguments)")
            #expect(result.errorOutput.contains("usage:"), "\(arguments)")
            #expect(result.output.isEmpty)
        }
        let help = await harness.run("help")
        #expect(help.exitCode == 0)
        #expect(help.output.contains("steam watch"))
        #expect(help.output.contains("Exit codes"))
        // Wrong usage never creates a library.
        #expect(!exists(harness.scratch.sub("library")))
    }

    @Test func theLibraryWorkflowFromSteamToVerify() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        let steam = harness.steam
        makeVideoItem(at: steam.workshopFolder("401"), title: "Ready clip", tags: ["Video", "Relaxing"])
        makeSceneItem(at: steam.depotItemFolder("402", bundleInternal: true), title: "Ready scene", tags: ["Scene", "Nature"])
        write(Data(count: 10), to: steam.workshopFolder("403").appendingPathComponent("scene.pkg"))
        steam.makeBaseDepot()

        let empty = await harness.run("status")
        #expect(empty.exitCode == 0)
        #expect(empty.output.contains("items: 0 with files"))
        #expect(empty.output.contains("base installation: not imported"))

        let scan = await harness.run("steam", "scan")
        #expect(scan.exitCode == 0)
        #expect(scan.output.contains("[complete] Workshop item 401"))
        #expect(scan.output.contains("[complete] item 402 (depot download)"))
        #expect(scan.output.contains("[waiting ] Workshop item 403"))
        #expect(scan.output.contains("not complete: no project.json yet"))
        #expect(scan.output.contains("[complete] base installation"))
        #expect(scan.output.contains("library: new"))
        let scanJSON = dictionary(try await harness.json("steam", "scan"))
        #expect(array(scanJSON["downloads"]).count == 4)
        #expect(scanJSON["steamRootExists"] as? Bool == true)

        let imported = await harness.run("steam", "import")
        #expect(imported.exitCode == LibraryCLI.exitPartial)       // 403 is still waiting
        #expect(imported.output.contains("3 imported, 0 unchanged, 1 waiting, 0 failed"))
        #expect(imported.output.contains("imported  base installation"))
        let again = await harness.run("steam", "import")
        #expect(again.output.contains("0 imported, 3 unchanged, 1 waiting, 0 failed"))
        #expect(await harness.run("steam", "import", "999").exitCode == LibraryCLI.exitNotFound)

        let status = dictionary(try await harness.json("status"))
        #expect(status["presentCount"] as? Int == 4)        // two items and two stock wallpapers
        #expect(status["basePresent"] as? Bool == true)
        #expect(status["schemaVersion"] as? Int == 9)

        let list = await harness.run("list")
        #expect(list.output.contains("Ready clip"))
        #expect(list.output.contains("stock-sunset"))
        #expect(list.output.hasSuffix("4 items\n"))
        let scenes = array(try await harness.json("list", "--kind", "scene", "--present", "--origin", "workshop"))
        #expect(scenes.map { $0["key"] as? String } == ["402"])
        #expect(await harness.run("search", "ready", "cl").output.contains("401"))
        #expect(await harness.run("search", "relaxing").output.hasSuffix("1 item\n"))
        #expect(await harness.run("list", "--tag", "nature", "--kind", "scene").output.contains("402"))
        #expect(await harness.run("tags").output.contains("Relaxing"))

        let info = await harness.run("info", "402")
        #expect(info.exitCode == 0)
        #expect(info.output.contains("payload: scene package scene.pkg"))
        #expect(info.output.contains("scene: 2 objects"))
        #expect(await harness.run("info", "nope").exitCode == LibraryCLI.exitNotFound)
        let infoJSON = dictionary(try await harness.json("info", "401"))
        #expect(dictionary(infoJSON["item"])["title"] as? String == "Ready clip")
        #expect((infoJSON["folder"] as? String)?.hasSuffix("library/items/401") == true)

        #expect(await harness.run("favourites", "add", "401", "402").exitCode == 0)
        #expect(await harness.run("favourites").output.contains("2 favourites"))
        #expect(await harness.run("favourites", "remove", "402").output.contains("no longer a favourite"))
        #expect(await harness.run("favourites", "add", "nope").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("list", "--favourite").output.hasSuffix("1 item\n"))

        #expect(await harness.run("collections", "create", "Evening").exitCode == 0)
        #expect(await harness.run("collections", "add", "Evening", "402", "401").output.contains("2 items added"))
        #expect(await harness.run("collections", "show", "Evening").output.contains("Ready scene"))
        #expect(await harness.run("collections").output.contains("Evening"))
        #expect(await harness.run("list", "--collection", "evening").output.hasSuffix("2 items\n"))
        #expect(await harness.run("list", "--collection", "Morning").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("collections", "rename", "Evening", "Night").exitCode == 0)
        #expect(await harness.run("collections", "delete", "Night").exitCode == 0)
        #expect(await harness.run("collections", "show", "Night").exitCode == LibraryCLI.exitNotFound)

        #expect(await harness.run("history", "add", "401", "--display", "1").exitCode == 0)
        #expect(await harness.run("history").output.contains("display 1  Ready clip"))
        #expect(await harness.run("history", "clear").exitCode == 0)

        let set = await harness.run("settings", "set", "402", "--volume", "0.4", "--network", "on", "--property", "schemecolor=1 0 0", "--property", "speed=2", "--property", "label=\"7\"")
        #expect(set.exitCode == 0)
        #expect(set.output.contains("volume 0.4, sound not chosen, outside network on, engine auto"))
        let settings = dictionary(try await harness.json("settings", "show", "402"))
        #expect(settings["networkAllowed"] as? Bool == true)
        #expect(dictionary(settings["properties"])["schemecolor"] as? String == "1 0 0")
        #expect(dictionary(settings["properties"])["speed"] as? Double == 2)
        #expect(dictionary(settings["properties"])["label"] as? String == "7")
        #expect(await harness.run("settings", "set", "402", "--unset", "speed").output.contains("speed") == false)
        #expect(await harness.run("settings", "set", "402", "--volume", "7").exitCode == LibraryCLI.exitUsage)
        #expect(await harness.run("settings", "reset", "402").output.contains("outside network off"))

        let verified = await harness.run("verify")
        #expect(verified.exitCode == 0)
        #expect(verified.output.contains("5 verified, 0 with problems"))       // the base, two items, two stock wallpapers
        try Data(repeating: 0, count: 4096).write(to: harness.scratch.sub("library/items/401").appendingPathComponent("clip.mp4"))
        let damaged = await harness.run("verify", "401")
        #expect(damaged.exitCode == LibraryCLI.exitPartial)
        #expect(damaged.output.contains("clip.mp4: the contents changed"))
        #expect(await harness.run("verify", "--base", "--quick").exitCode == 0)

        // Removing our copy never touches Steam's, and the item is not pulled in again by itself.
        #expect(await harness.run("remove", "401").output.contains("our copy removed, record kept"))
        #expect(exists(steam.workshopFolder("401").appendingPathComponent("clip.mp4")))
        #expect(await harness.run("list", "--missing").output.contains("401"))
        #expect(await harness.run("steam", "import").output.contains("skipped   item 401"))
        let named = await harness.run("steam", "import", "401")
        #expect(named.exitCode == 0)
        #expect(named.output.contains("imported  item 401"))
        #expect(await harness.run("remove", "401", "--forget").exitCode == 0)
        #expect(await harness.run("info", "401").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("remove", "stock-sunset").exitCode == LibraryCLI.exitFailure)

        let rescan = await harness.run("rescan")
        #expect(rescan.exitCode == 0)
        #expect(rescan.output.contains("2 stock wallpapers"))
        #expect(await harness.run("remove", "--base").exitCode == 0)
        #expect(await harness.run("status").output.contains("base installation: not imported"))
        // Nothing of ours ever appeared in the Steam tree.
        #expect(!exists(steam.root.appendingPathComponent("library.sqlite")))
        #expect(exists(steam.baseDepotFolder().appendingPathComponent("bin/wallpaper32.exe")))
    }

    @Test func importByHandReportsSpaceSteamAndPartialFailures() async throws {
        var harness = Harness()
        defer { harness.scratch.remove() }
        let good = makeVideoItem(at: harness.scratch.sub("src/801"), title: "By hand", payloadBytes: 50_000)
        let imported = await harness.run("import", good.path)
        #expect(imported.exitCode == 0)
        #expect(imported.output.contains("801: imported video \"By hand\", 3 files"))
        #expect(imported.output.contains("verified (full)"))
        #expect(await harness.run("import", good.path).output.contains("unchanged since the last import"))
        let other = makeVideoItem(at: harness.scratch.sub("src/anything"), title: "Named")
        #expect(await harness.run("import", other.path, "--workshop-id", "802", "--quick", "--copy").output.contains("802: imported"))

        let missing = await harness.run("import", harness.scratch.sub("src/none").path)
        #expect(missing.exitCode == LibraryCLI.exitNotFound)
        #expect(missing.errorOutput.contains("does not exist"))
        write("not a folder", to: harness.scratch.sub("src/plain-file"))
        let plainFile = await harness.run("import", harness.scratch.sub("src/plain-file").path)
        #expect(plainFile.exitCode == LibraryCLI.exitFailure)
        #expect(plainFile.errorOutput.contains("is not a folder"))
        let mixed = await harness.run("import", harness.scratch.sub("src/none").path, good.path)
        #expect(mixed.exitCode == LibraryCLI.exitPartial)
        #expect(mixed.output.contains("failed"))

        // Inside the Steam folder only content folders can be imported.
        makeVideoItem(at: harness.steam.root.appendingPathComponent("userdata/5"))
        let denied = await harness.run("import", harness.steam.root.appendingPathComponent("userdata/5").path)
        #expect(denied.exitCode == LibraryCLI.exitSteamDenied)
        #expect(await harness.run("--library", harness.steam.root.appendingPathComponent("steamapps/lib").path, "status").exitCode == LibraryCLI.exitSteamDenied)

        // Ten gibibytes free and ten must stay free: a copy of any size is refused.
        harness.environment.storeOptions = harness.steam.storeOptions(free: 10 * ByteCount.gibibyte)
        let big = makeVideoItem(at: harness.scratch.sub("src/803"), payloadBytes: 2_000_000)
        let refused = await harness.run("--min-free-gib", "10", "import", big.path, "--copy")
        #expect(refused.exitCode == LibraryCLI.exitNoSpace)
        #expect(refused.errorOutput.contains("not enough free space"))
        #expect(refused.errorOutput.contains("MiB is missing"))
        #expect(await harness.run("--min-free-gib", "9", "import", big.path, "--copy").exitCode == 0)
        // The base installation is recognised by its shaders folder.
        let depot = harness.steam.makeBaseDepot()
        let base = await harness.run("import", depot.path)
        #expect(base.output.contains("base: imported base"))
        #expect(base.output.contains("2 stock wallpapers"))
        #expect(base.output.contains("note: not needed and not copied: bin, launcher.exe"))
    }

    @Test func textOutputCannotBeSteeredByATitle() async throws {
        let harness = Harness()
        defer { harness.scratch.remove() }
        let title = "Nice\u{1B}[2J\u{1B}[31m title\nnote: fake line \u{202E}gpj.exe\u{7}"
        let source = makeVideoItem(at: harness.scratch.sub("src/901"), title: title)
        #expect(await harness.run("import", source.path).exitCode == 0)
        for command in [["list"], ["info", "901"], ["search", "nice"], ["favourites", "add", "901"], ["favourites"]] {
            let result = await harness.run(command)
            #expect(result.exitCode == 0)
            #expect(!result.output.unicodeScalars.contains { ($0.value < 0x20 && $0 != "\n") || $0.value == 0x202E || $0.value == 0x7F })
            // The title cannot start a line of its own.
            #expect(!result.output.split(separator: "\n").contains { $0.hasPrefix("note: fake line") })
        }
        let raw = await harness.run("--json", "info", "901")
        #expect(!raw.output.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x202E })
        #expect(raw.output.contains("\\u202e"))
        let parsed = dictionary(try JSONSerialization.jsonObject(with: Data(raw.output.utf8)))
        #expect(dictionary(parsed["item"])["title"] as? String == title)
        let failure = await harness.run("info", "no\u{1B}[31m\nsuch")
        #expect(failure.exitCode == LibraryCLI.exitNotFound)
        #expect(!failure.errorOutput.unicodeScalars.contains { $0.value == 0x1B })
        #expect(failure.errorOutput.split(separator: "\n").count == 1)
    }

    @Test func theWatchImportsWhenADownloadHasSettled() async throws {
        var harness = Harness()
        defer { harness.scratch.remove() }
        makeVideoItem(at: harness.steam.workshopFolder("601"), title: "Arrived")
        write(Data(count: 10), to: harness.steam.workshopFolder("602").appendingPathComponent("scene.pkg"))
        let lines = LineCollector()
        harness.environment.liveOutput = { lines.append($0) }
        let result = await harness.run("steam", "watch", "--passes", "3", "--interval", "1")
        #expect(result.exitCode == 0)
        let text = lines.all
        #expect(text.first?.hasPrefix("watching ") == true)
        #expect(text.filter { $0.contains("waiting   item 601") }.count == 1)
        #expect(text.filter { $0.contains("waiting   item 602: no project.json yet") }.count == 1)      // said once, not in every look
        #expect(text.filter { $0.contains("imported  item 601") }.count == 1)
        #expect(text.last == "watch ended after 3 looks")
        #expect(result.output == text.joined(separator: "\n") + "\n")
        #expect(exists(harness.scratch.sub("library/items/601/clip.mp4")))
        #expect(!exists(harness.scratch.sub("library/items/602")))

        // In JSON mode every event is one object on one line.
        makeVideoItem(at: harness.steam.workshopFolder("603"))
        harness.environment.liveOutput = nil
        let jsonRun = await harness.run("--json", "steam", "watch", "--passes", "2")
        let events = try jsonRun.output.split(separator: "\n").map { dictionary(try JSONSerialization.jsonObject(with: Data($0.utf8))) }
        #expect(events.contains { $0["kind"] as? String == "imported" && $0["workshopID"] as? String == "603" })
        // A stop request ends the watch after the look it is in.
        harness.environment.shouldStop = { true }
        #expect(await harness.run("steam", "watch").output.contains("watch ended after 1 look"))
        #expect(await harness.run("--steam-root", harness.scratch.sub("nowhere").path, "steam", "scan").exitCode == LibraryCLI.exitNotFound)
    }

    @Test func wantedListsFromPagesTextAndACollectionBecomeAPlanAndCommands() async throws {
        var harness = Harness()
        defer { harness.scratch.remove() }
        let favouritesParameters = { (page: Int) in "{\"appid\":\"431960\",\"browsefilter\":\"myfavorites\",\"numperpage\":\"30\",\"p\":\"\(page)\"}" }
        let page1 = harness.file("fav-01.html", Pages.grid((1...30).map { (String(7000 + $0), "Favourite \($0)") }, parameters: favouritesParameters(1), paging: "Showing 1-30 of 32 entries"))
        let page2 = try Pages.webArchive(html: Pages.grid([("7031", "Favourite 31"), ("7032", "Favourite 32")], parameters: favouritesParameters(2), paging: "Showing 31-32 of 32 entries"),
                                         address: "https://steamcommunity.com/id/someone/myworkshopfiles/?appid=431960&browsefilter=myfavorites&numperpage=30&p=2")
        let page2Path = harness.scratch.url.appendingPathComponent("input/fav-02.webarchive")
        write(page2, to: page2Path)

        // Given in the wrong order; the page numbers put them right.
        let favourites = await harness.run("wanted", "import", page2Path.path, page1)
        #expect(favourites.exitCode == 0)
        #expect(favourites.output.contains("favourites (favourites): 32 items from 2 saved pages"))
        #expect(favourites.output.contains("32 items marked as favourites"))
        #expect(favourites.output.contains("complete: the source says 32 entries and 32 were found"))
        let shown = array(try await harness.json("wanted", "show", "favourites"))
        #expect(shown.first?["workshopID"] as? String == "7001")
        #expect(shown.last?["workshopID"] as? String == "7032")
        #expect(shown.first?["title"] as? String == "Favourite 1")

        let subscriptions = harness.file("subs-01.html", Pages.subscriptions([("8001", "Sub one"), ("7002", "Favourite 2"), ("8003", "Sub three")], withIDs: true,
                                                                             paging: "Showing 1-30 of 61 entries", page: 1))
        let partial = await harness.run("wanted", "import", subscriptions)
        #expect(partial.exitCode == LibraryCLI.exitPartial)
        #expect(partial.output.contains("NOT complete: the source says 61 entries, 3 were found"))
        #expect(partial.output.contains("missing pages: 2, 3"))

        let text = harness.file("ids.txt", "9001\nhttps://steamcommunity.com/sharedfiles/filedetails/?id=9002\nnot an id at all\n")
        let manual = await harness.run("wanted", "import", text)
        #expect(manual.exitCode == LibraryCLI.exitPartial)
        #expect(manual.output.contains("manual (custom): 2 items from 1 text file"))
        #expect(manual.output.contains("not an id: ids.txt, line 3"))

        let own = harness.file("my-01.html", Pages.grid([("9101", "My work")], parameters: "{\"appid\":\"431960\",\"numperpage\":\"30\"}", paging: "Showing 1-1 of 1 entries"))
        let unknown = await harness.run("wanted", "import", own)
        #expect(unknown.exitCode == LibraryCLI.exitFailure)
        #expect(unknown.errorOutput.contains("--kind"))
        #expect(await harness.run("wanted", "import", own, "--kind", "own").output.contains("own (own): 1 items"))
        let login = harness.file("login.html", "<html><head><title>Sign In</title></head><body><div data-featuretarget=\"login\"></div></body></html>")
        #expect(await harness.run("wanted", "import", login).errorOutput.contains("sign-in page"))
        #expect(await harness.run("wanted", "import", text, own).exitCode == LibraryCLI.exitFailure)     // pages and text mixed
        #expect(await harness.run("wanted", "import", harness.scratch.sub("input/none.html").path).exitCode == LibraryCLI.exitFailure)

        // The Web API: a collection, then sizes and titles for everything that is wanted.
        let server = StubServer { request, _ in
            if request.url.path.contains("GetCollectionDetails") {
                let id = request.fields.first { $0.name == "publishedfileids[0]" }?.value ?? ""
                guard id == "900" else { return .json("{\"response\": {\"result\": 1, \"resultcount\": 1, \"collectiondetails\": [{\"publishedfileid\": \"\(id)\", \"result\": 9}]}}") }
                return .json("""
                    {"response": {"result": 1, "resultcount": 1, "collectiondetails": [{"publishedfileid": "900", "result": 1, "children": [
                      {"publishedfileid": "9502", "sortorder": 2, "filetype": 0}, {"publishedfileid": "9501", "sortorder": 1, "filetype": 0}]}]}}
                    """)
            }
            return .json(detailsReply(requestedIDs(request).map { id in
                switch id {
                case "8003": return goneEntry(id: id)
                case "7001": return detailsEntry(id: id, title: "Big favourite video", size: 3 * 1024 * 1024 * 1024, tags: ["Video", "Everyone"])
                case "8001": return detailsEntry(id: id, title: "Sub scene", size: 30 * 1024 * 1024, tags: ["Scene"])
                default: return detailsEntry(id: id, title: "Scene \(id)", size: 10 * 1024 * 1024, tags: ["Scene", "Everyone"])
                }
            }))
        }
        harness.environment.clientConfiguration = server.configuration()
        let collection = await harness.run("wanted", "import", "--collection", "https://steamcommunity.com/sharedfiles/filedetails/?id=900", "--as-collection", "From Steam")
        #expect(collection.exitCode == 0)
        #expect(collection.output.contains("collection-900: 2 items from collection 900"))
        #expect(await harness.run("collections", "show", "From Steam").output.contains("2 items"))
        #expect(array(try await harness.json("wanted", "show", "collection-900")).map { $0["workshopID"] as? String } == ["9501", "9502"])
        #expect(await harness.run("wanted", "import", "--collection", "901").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("wanted", "lists").output.contains("5 lists"))

        let before = server.requests.count
        let refresh = await harness.run("metadata", "refresh")
        #expect(refresh.exitCode == 0)
        #expect(refresh.output.contains("asked about 39 ids: 38 available, 1 not found (removed, or not public)"))
        #expect(server.requests.count == before + 1)
        #expect(await harness.run("metadata", "refresh").output.contains("nothing to refresh"))
        #expect(server.requests.count == before + 1)
        #expect(await harness.run("metadata", "show", "7001").output.contains("title: Big favourite video"))
        #expect(await harness.run("metadata", "show", "8003").output.contains("status: unavailable (result 9)"))
        #expect(await harness.run("metadata", "show", "424242").exitCode == LibraryCLI.exitNotFound)
        #expect(await harness.run("search", "big", "favourite").output.contains("7001"))
        #expect(await harness.run("list", "--missing", "--kind", "video").output.hasSuffix("1 item\n"))

        // One favourite is already here.
        let have = makeVideoItem(at: harness.scratch.sub("src/7002"), title: "Favourite 2")
        #expect(await harness.run("import", have.path).exitCode == 0)

        let planText = await harness.run("wanted", "plan", "--free-gib", "6", "--base-reserve-mib", "0")
        #expect(planText.exitCode == 0)
        #expect(planText.output.contains("lists: favourites, collection-900, manual, own, subscriptions   order: favourites-first"))
        #expect(planText.output.contains("left for wallpapers: 1.00 GiB"))
        let plan = dictionary(try await harness.json("wanted", "plan", "--free-gib", "6", "--base-reserve-mib", "0"))
        // 31 favourites are wanted (one is here): 30 scenes of 10 MiB fit into 1 GiB, the 3 GiB video does not.
        // Then five more scenes of 10 MiB and 8001 (30 MiB). 8003 is not found by the Workshop; it is
        // on his subscriptions list, so it may be private and counts as not public.
        #expect(plan["wantedCount"] as? Int == 37)
        #expect(plan["presentCount"] as? Int == 1)
        #expect(plan["unavailableCount"] as? Int == 0)
        #expect(plan["notPublicCount"] as? Int == 1)
        #expect(planText.output.contains("not public: 1 items"))
        #expect(plan["fitCount"] as? Int == 36)
        let rows = array(plan["rows"])
        #expect(rows.first?["favourite"] as? Bool == true)
        #expect(rows.first { $0["workshopID"] as? String == "7001" }?["fits"] as? Bool == false)

        let console = await harness.run("wanted", "commands", "--free-gib", "6", "--base-reserve-mib", "0", "--fits-only", "--list", "favourites")
        #expect(console.exitCode == 0)
        let consoleLines = console.output.split(separator: "\n")
        #expect(consoleLines.count == 30)
        #expect(consoleLines.allSatisfy { $0.hasPrefix("workshop_download_item 431960 70") })
        #expect(!console.output.contains("7002\n"))        // already in the library
        #expect(!console.output.contains("7001\n"))        // does not fit

        let many = await harness.run("wanted", "commands", "--format", "steamcmd", "--per-file", "20")
        #expect(many.exitCode == LibraryCLI.exitUsage)        // two script files need a folder
        let out = harness.scratch.sub("commands")
        let written = await harness.run("wanted", "commands", "--format", "steamcmd", "--per-file", "20", "--install-dir", "/Volumes/Disk/we", "--out", out.path)
        #expect(written.exitCode == 0)
        #expect(written.output.contains("38 items"))
        #expect(written.output.contains("left out: 1 already in the library, 0 not downloadable"))
        #expect(written.output.contains("included: 1 items that the Workshop does not show publicly"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["we-items-001.txt", "we-items-002.txt"])
        let script = try #require(readText(out.appendingPathComponent("we-items-002.txt")))
        #expect(script.contains("force_install_dir \"/Volumes/Disk/we\"\nlogin YOUR_STEAM_LOGIN\n"))
        #expect(script.hasSuffix("quit\n"))
        #expect(await harness.run("wanted", "commands", "--out", out.path).output.contains("steam-console-commands.txt"))
        let intoSteam = await harness.run("wanted", "commands", "--out", harness.steam.root.appendingPathComponent("steamapps/driftglass").path)
        #expect(intoSteam.exitCode == LibraryCLI.exitSteamDenied)
        #expect(!exists(harness.steam.root.appendingPathComponent("steamapps/driftglass")))

        #expect(await harness.run("wanted", "delete", "manual").exitCode == 0)
        #expect(await harness.run("wanted", "show", "manual").exitCode == LibraryCLI.exitNotFound)

        // Without a network the stored lists, sizes and plans are still there; only the refresh fails.
        let offline = StubServer { _, _ in StubServer.Reply(status: 503) }
        var configuration = offline.configuration()
        configuration.maximumAttempts = 2
        harness.environment.clientConfiguration = configuration
        let failed = await harness.run("metadata", "refresh", "--all")
        #expect(failed.exitCode == LibraryCLI.exitNetwork)
        #expect(failed.errorOutput.contains("HTTP 503"))
        #expect(await harness.run("wanted", "plan", "--free-gib", "6").exitCode == 0)
        #expect(dictionary(try await harness.json("status"))["metadataCount"] as? Int == 39)
    }

    @Test func previewsAreFetchedOnRequest() async throws {
        var harness = Harness()
        defer { harness.scratch.remove() }
        let holder = HostHolder()
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4])
        let server = StubServer { request, _ in
            request.method == "GET" ? StubServer.Reply(status: 200, headers: [:], body: png)
                : .json(detailsReply(requestedIDs(request).map { detailsEntry(id: $0, title: "P\($0)", size: 5, tags: ["Scene"], preview: "https://\(holder.host)/ugc/\($0)/A/") }))
        }
        holder.host = server.host
        harness.environment.clientConfiguration = server.configuration()
        let list = harness.file("ids.txt", "5001\n5002\n")
        #expect(await harness.run("wanted", "import", list, "--list", "mine").exitCode == 0)
        #expect(await harness.run("metadata", "refresh").exitCode == 0)
        #expect(server.requests.filter { $0.method == "GET" }.isEmpty)        // no images unless asked for
        let previews = await harness.run("metadata", "refresh", "--previews")
        #expect(previews.exitCode == 0)
        #expect(previews.output.contains("previews: 2 fetched, 0 failed"))
        #expect(server.requests.filter { $0.method == "GET" }.count == 2)
        #expect(await harness.run("info", "5001").output.contains("library/cache/previews/5001.png"))
        #expect(await harness.run("metadata", "show", "5002").output.contains("5002.png"))
    }
}

/// Collects the live output of a command.
final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}
