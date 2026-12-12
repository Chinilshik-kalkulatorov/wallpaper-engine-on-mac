import Foundation
import Testing
@testable import AgentCore

// Increment 11, round 1 (docs/02-architecture.md, "Increment 11 contract" with its amendment of
// 2026-12-02): the capabilities `snapshot`, `preset-files` and `steam-row`, without a screen.
// Nothing here looks at the real Steam: the helper is a script the test writes, the Steam root
// does not exist, and no test asks the process list for the client's name.

@Suite("Increment 11: the message shapes")
struct IncrementElevenProtocolTests {
    @Test func theThreeCapabilitiesAreAnnounced() {
        let names = AgentCapability.names(sceneHostAvailable: false)
        #expect(names.contains("snapshot") && names.contains("preset-files") && names.contains("steam-row"))
        #expect(!names.contains("downloads"), "the amendment dropped the downloads helper")
        #expect(AgentState.currentVersion == 2, "message shapes stay version 2")
        #expect(ErrorCode(rawValue: "no-snapshot") == .noSnapshot)
    }

    /// "Versions" of the contract: 1.0.0, and a round build says its round.
    @Test func theVersionIsOnePointZeroAndARoundBuildSaysItsRound() {
        #expect(AgentBuild.version == "1.1.1")
        // The release 1.1.1 (contract of increment 13): no round, `--version` prints the plain 1.1.1.
        #expect(AgentBuild.round == "", "the release build carries no round")
        #expect(AgentBuild.text == "1.1.1")
    }

    @Test func snapshotIsARequestWithThreeActions() throws {
        for action in SnapshotAction.allCases {
            let request = try ControlRequest.parse(line: #"{"request":"snapshot","action":"\#(action.rawValue)"}"#).get()
            #expect(request == .snapshot(action: action) && request.name == "snapshot")
            #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        }
        #expect(SnapshotAction.allCases.map(\.rawValue) == ["take", "restore", "drop"])
        for line in [#"{"request":"snapshot"}"#, #"{"request":"snapshot","action":"keep"}"#, #"{"request":"snapshot","action":1}"#] {
            guard case .failure(let error) = ControlRequest.parse(line: line) else { Issue.record("\(line) was taken"); continue }
            #expect(error.code == .badRequest && error.message.contains("take, restore, drop"))
        }
    }

    @Test func setTakesAPresetRoot() throws {
        let line = #"{"request":"set","path":"/library/items/1","presetRoot":"/library/items/2"}"#
        let request = try ControlRequest.parse(line: line).get()
        #expect(request == .set(path: "/library/items/1", display: nil, muted: true, presetRoot: "/library/items/2"))
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        // Absent and null mean none, and the line of a set without one is the one an older agent knows.
        #expect(try ControlRequest.parse(line: #"{"request":"set","path":"/a","presetRoot":null}"#).get() == .set(path: "/a", display: nil, muted: true))
        #expect(!ControlRequest.set(path: "/a", display: nil, muted: true).encodedLine().contains("presetRoot"))
        for bad in [#""relative/folder""#, #""""#, "7", "true", #"["/a"]"#, #""/a\u0000b""#] {
            guard case .failure(let error) = ControlRequest.parse(line: #"{"request":"set","path":"/a","presetRoot":\#(bad)}"#) else {
                Issue.record("presetRoot \(bad) was taken")
                continue
            }
            #expect(error.code == .badRequest && error.message.contains("presetRoot"))
        }
    }

    @Test func aPlaylistItemAndTheScreensaversItemCarryThePresetRoot() throws {
        let raw: [String: Any] = ["key": "k", "path": "/items/1", "presetRoot": "/items/2"]
        let item = try PlaylistItem.parse(raw).get()
        #expect(item.presetRoot == "/items/2")
        #expect(try PlaylistItem.parse(item.jsonObject).get() == item)
        #expect(try JSONDecoder().decode(PlaylistItem.self, from: JSONEncoder().encode(item)) == item)
        // A playlist saved before the field existed still decodes.
        let old = #"{"key":"k","path":"/w","muted":true,"properties":{},"allowNetwork":false,"options":{},"engine":"auto"}"#
        #expect(try JSONDecoder().decode(PlaylistItem.self, from: Data(old.utf8)).presetRoot == nil)
        guard case .failure(let failure) = PlaylistItem.parse(["key": "k", "path": "/w", "presetRoot": "files"]) else {
            Issue.record("a relative presetRoot was taken")
            return
        }
        #expect(failure.code == .badRequest)
        let source = try ScreensaverSource.parse(["path": "/items/1", "presetRoot": "/items/2"]).get()
        #expect(source.item?.presetRoot == "/items/2")
        #expect((source.jsonObject as? [String: Any])?["presetRoot"] as? String == "/items/2")
    }

    @Test func theStateCarriesTheSnapshotTheRowAndTheFileCounts() throws {
        var web = WebStatus(origin: "dgitem://item-0", entry: "index.html", itemKey: "k", dataStore: nil, announcedFrameRate: 30,
                            network: WebStatus.Network(allowed: false))
        web.files = WebStatus.Files(answered: 4, unanswered: 1, underFiles: 3, underFilesUnanswered: 1, presetRoot: true, fromPreset: 2)
        var wallpaper = WallpaperState(source: "/items/2", kind: "web", title: "T", media: "/items/1/index.html", playbackFile: "/items/1/index.html",
                                       remuxed: false, muted: true, codec: "", videoWidth: 0, videoHeight: 0, frameRate: 0, duration: 0,
                                       position: 0, loopCount: 0, renderer: RendererStatus(kind: "web", web: web))
        wallpaper.presetRoot = "/items/2"
        let display = DisplayState(id: 1, uuid: "U", name: "D", pointWidth: 1, pointHeight: 1, layerScale: 1, layerPixelWidth: 1, layerPixelHeight: 1,
                                   windowNumber: nil, windowVisible: true, wallpaper: wallpaper, playing: true, pauseReasons: [], error: nil)
        let row = SteamRowStatus(installed: true, patched: false, steamRunning: true, lastRunAt: 1_800_000_000, lastResult: "steam-running",
                                 lastDetail: "the client runs", runs: 1)
        let state = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [display],
                               process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0),
                               snapshot: SnapshotState(takenAt: 1_800_000_001, layout: "separate", entries: 1), steamRow: row)
        let line = ControlReply(failure: nil, state: state, opens: MenuOpening(url: "https://help.wallpaperengine.io/")).encodedLine()
        let reply = try ControlReply.decode(line: line)
        #expect(reply.state == state && reply.opens?.url == "https://help.wallpaperengine.io/")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let rowObject = try #require((object["state"] as? [String: Any])?["steamRow"] as? [String: Any])
        // The six names of the contract, in the types a client decodes plainly.
        #expect(rowObject["installed"] as? Bool == true && rowObject["patched"] as? Bool == false && rowObject["steamRunning"] as? Bool == true)
        #expect(rowObject["lastRunAt"] as? Double == 1_800_000_000 && rowObject["lastResult"] as? String == "steam-running")
        #expect(rowObject["lastDetail"] as? String == "the client runs")
        // A reply of an agent without the three capabilities still decodes.
        let older = ControlReply(failure: nil, state: AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [],
                                                                 process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0)))
        let decoded = try ControlReply.decode(line: older.encodedLine())
        #expect(decoded.state.snapshot == nil && decoded.state.steamRow == nil && decoded.opens == nil)
        // Before the first run the names that are always present are there.
        let fresh = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(SteamRowStatus())) as? [String: Any])
        #expect(fresh["installed"] as? Bool == false && fresh["patched"] as? Bool == false && fresh["steamRunning"] as? Bool == false)
        #expect(fresh["lastResult"] as? String == "not-run" && fresh["lastRunAt"] == nil && fresh["lastDetail"] == nil)
    }

    @Test func theClientHasTheCommands() throws {
        func parse(_ arguments: [String]) throws -> ClientInvocation.Action {
            try ClientInvocation.parse(arguments, currentDirectory: "/work", home: "/Users/someone").action
        }
        #expect(try parse(["snapshot", "take"]) == .request(.snapshot(action: .take)))
        #expect(try parse(["snapshot", "restore"]) == .request(.snapshot(action: .restore)))
        #expect(try parse(["snapshot", "drop"]) == .request(.snapshot(action: .drop)))
        #expect(throws: (any Error).self) { try parse(["snapshot"]) }
        #expect(throws: (any Error).self) { try parse(["snapshot", "keep"]) }
        #expect(try parse(["set", "/items/1", "--preset-root", "preset"])
            == .request(.set(path: "/items/1", display: nil, muted: true, presetRoot: "/work/preset")))
        #expect(throws: (any Error).self) { try parse(["pause", "--preset-root", "/p"]) }
        #expect(ClientInvocation.usage.contains("snapshot take|restore|drop") && ClientInvocation.usage.contains("--preset-root"))
    }
}

@Suite("Increment 11: the snapshot of the saved state")
struct SnapshotStateTests {
    static let start = PlaylistClockReading(wall: 1_800_000_000, monotonic: 100)

    static func runner(_ name: String, count: Int = 3) -> PlaylistRunner {
        PlaylistRunner(spec: PlaylistSpec(name: name, items: (0..<count).map { PlaylistItem(key: "k\($0)", path: "/w/\($0)") }), at: start, seed: 1)
    }

    @Test func aSnapshotHoldsTheWallpapersThePlaylistsAndTheLayoutAndNothingElse() throws {
        var state = PersistedState()
        state.recordSet(path: "/items/1", muted: false, displayUUID: nil, properties: ["speed": .number(2)], allowNetwork: true,
                        options: OptionChanges(flip: true), presetRoot: "/items/9")
        state.recordPlaylist(Self.runner("Вечер"), displayUUID: "A")
        state.recordStop(displayUUID: "B")
        state.layout = .clone
        state.separate = SavedWallpapers(all: PersistedState.Entry(path: "/items/3"), displays: [:])
        var rules = AgentRules()
        rules.fps = 24
        state.rules = rules
        let snapshot = state.snapshot(takenAt: 5)
        #expect(snapshot.takenAt == 5 && snapshot.all == state.all && snapshot.displays == state.displays)
        #expect(snapshot.layout == .clone && snapshot.separate == state.separate)
        #expect(snapshot.all?.presetRoot == "/items/9", "the preset root is saved with the wallpaper")
        #expect(SnapshotState(snapshot) == SnapshotState(takenAt: 5, layout: "clone", entries: 2), "the stop of display B shows nothing")
        // It survives a round trip (it is plain data).
        #expect(try JSONDecoder().decode(WallpaperSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)

        // The owner changes everything; the snapshot puts the wallpapers and the layout back and
        // leaves the rules he changed meanwhile alone.
        var later = state
        later.recordSet(path: "/items/7", muted: true, displayUUID: nil)
        later.layout = nil
        later.separate = nil
        var newRules = AgentRules()
        newRules.fps = 60
        later.rules = newRules
        later.recordSceneOutcome(SceneEngineOutcome(engine: "wm", others: [], sceneModified: 1, decided: 2), itemKey: "k")
        later.apply(snapshot)
        #expect(later.all == state.all && later.displays == state.displays && later.layout == .clone && later.separate == state.separate)
        #expect(later.rules?.fps == 60 && later.sceneOutcomes?["k"] != nil)
    }

    @Test func anEmptyStateGivesAnEmptySnapshot() {
        let snapshot = PersistedState().snapshot(takenAt: 1)
        #expect(SnapshotState(snapshot) == SnapshotState(takenAt: 1, layout: "separate", entries: 0))
        var state = PersistedState()
        state.recordSet(path: "/items/1", muted: true, displayUUID: "A")
        state.apply(snapshot)
        #expect(state.all == nil && state.displays.isEmpty, "restoring an empty snapshot leaves nothing to show")
    }

    // Review of increment 11, round 1.

    @Test func aPlaylistsClockStandsStillInASnapshot() {
        func reading(_ seconds: Double) -> PlaylistClockReading {
            PlaylistClockReading(wall: Self.start.wall + seconds, monotonic: Self.start.monotonic + seconds)
        }
        let spec = PlaylistSpec(name: "Вечер", items: (0..<3).map { PlaylistItem(key: "k\($0)", path: "/w/\($0)") }, mode: .timer, interval: 600)
        var runner = PlaylistRunner(spec: spec, at: Self.start, seed: 1)
        runner.shown()
        // It plays and is seen for 100 s; the saved state gets the runner as it is, still counting.
        runner.schedule.observe(at: reading(0), seen: true)
        runner.schedule.observe(at: reading(100), seen: true)
        var state = PersistedState()
        state.recordPlaylist(runner, displayUUID: nil)
        state.recordPlaylist(runner, displayUUID: "A")
        state.separate = SavedWallpapers(all: PersistedState.Entry(path: nil, playlist: runner), displays: ["B": PersistedState.Entry(path: nil, playlist: runner)])
        #expect(state.all?.playlist?.schedule.isCounting == true)

        let snapshot = state.snapshot(takenAt: 7)
        #expect(snapshot.all == state.all && snapshot.displays == state.displays && snapshot.separate == state.separate, "what is saved is the same")
        let kept = [snapshot.all?.playlist, snapshot.displays["A"]?.playlist, snapshot.separate?.all?.playlist, snapshot.separate?.displays["B"]?.playlist]
        for var copy in kept.compactMap({ $0 }) {
            #expect(!copy.schedule.isCounting && copy.schedule.seenSeconds == 100)
            // Restored 700 s later, as `playPlaylist` observes it: nothing was added, nothing is due.
            copy.schedule.observe(at: reading(800), seen: false)
            #expect(copy.schedule.seenSeconds == 100 && !copy.schedule.isDue)
            #expect(copy.schedule.secondsUntilChange(at: reading(800)) == 500)
        }
        #expect(kept.compactMap { $0 }.count == 4)
        // The copy that was left counting shows what went wrong before: 700 s that nobody saw.
        var counting = runner
        counting.schedule.observe(at: reading(800), seen: false)
        #expect(counting.schedule.seenSeconds == 800 && counting.schedule.isDue)
        // `rest` is what the agent applies to any runner that begins to play again.
        var rested = runner
        rested.schedule.rest()
        rested.schedule.observe(at: reading(800), seen: true)
        #expect(rested.schedule.seenSeconds == 100 && rested.schedule.isCounting)
        rested.schedule.observe(at: reading(900), seen: true)
        #expect(rested.schedule.seenSeconds == 200)
    }

    @Test func whatDidNotShowWhenTheSnapshotWasTakenIsNotCountedAndStaysAway() throws {
        var state = PersistedState()
        state.recordSet(path: "/items/1", muted: true, displayUUID: nil)
        state.recordSet(path: "/items/2", muted: true, displayUUID: "A")
        state.recordSet(path: "/items/3", muted: true, displayUUID: "B")
        let shown = state.snapshot(takenAt: 1)
        #expect(shown.notShown.isEmpty && SnapshotState(shown).entries == 3)
        #expect(!shown.leavesEmpty(displayUUID: "A") && !shown.leavesEmpty(displayUUID: nil))

        // Display A and every display without an entry of its own showed nothing.
        let partly = state.snapshot(takenAt: 1, notShown: ["A", WallpaperSnapshot.everyDisplay, "C"])
        #expect(SnapshotState(partly).entries == 1, "only B's own")
        #expect(partly.leavesEmpty(displayUUID: "A") && partly.leavesEmpty(displayUUID: "C") && partly.leavesEmpty(displayUUID: nil))
        #expect(!partly.leavesEmpty(displayUUID: "B"))
        // What is saved is untouched by it: a restore puts the saved state back whole.
        #expect(partly.all == state.all && partly.displays == state.displays)
        var later = PersistedState()
        later.apply(partly)
        #expect(later.all?.path == "/items/1" && later.displays["A"]?.path == "/items/2")
        #expect(try JSONDecoder().decode(WallpaperSnapshot.self, from: JSONEncoder().encode(partly)) == partly)
    }

    @Test func aSavedStateWithoutAPresetRootStillLoads() throws {
        let old = #"{"version":1,"all":{"path":"/items/1","muted":true},"displays":{}}"#
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(old.utf8))
        #expect(state.all?.path == "/items/1" && state.all?.presetRoot == nil)
        var changed = state
        changed.recordSet(path: "/items/1", muted: true, displayUUID: nil)
        let written = String(decoding: try JSONEncoder().encode(changed), as: UTF8.self)
        #expect(!written.contains("presetRoot"), "left out when the set named none")
    }
}

@Suite("Increment 11: a preset's files behind the item folder")
struct PresetFilesTests {
    /// An item folder and a preset folder next to it, as the library holds them.
    struct Tree {
        let scratch: Scratch
        var item: URL { scratch.url.appendingPathComponent("items/100", isDirectory: true) }
        var presetFolder: URL { scratch.url.appendingPathComponent("items/200", isDirectory: true) }
        var preset: WebPresetFiles { WebPresetFiles(presetRoot: presetFolder) }

        init() throws {
            scratch = try Scratch()
            try scratch.write("items/100/index.html", "<html></html>")
            try scratch.write("items/100/files/own.txt", "the item's own")
            try scratch.write("items/100/files/both.txt", "from the item")
            try scratch.write("items/200/project.json", #"{"preset":{},"dependency":"100"}"#)
            try scratch.write("items/200/files/picture.png", "from the preset")
            try scratch.write("items/200/files/both.txt", "from the preset")
            try scratch.write("items/200/files/deep/er/sound.ogg", "ogg")
            try scratch.write("items/200/files/with space.png", "space")
            try scratch.write("items/200/secret.txt", "not under files")
            try scratch.write("outside/secret.txt", "outside both roots")
        }

        func resolve(_ path: String, preset: WebPresetFiles? = nil, usePreset: Bool = true) -> Result<WebFile, WebResourceError> {
            WebPathResolver.resolve(encodedPath: path, root: item, preset: usePreset ? (preset ?? self.preset) : nil)
        }
    }

    @Test func aRequestUnderFilesTheItemDoesNotHaveIsAnsweredFromThePreset() throws {
        let tree = try Tree()
        let picture = try tree.resolve("/files/picture.png").get()
        #expect(picture.fromPreset && picture.file.path.hasSuffix("/items/200/files/picture.png"))
        #expect(try tree.resolve("/files/deep/er/sound.ogg").get().fromPreset)
        #expect(try tree.resolve("/files/with%20space.png").get().file.lastPathComponent == "with space.png")
        // Without the second root the same request finds nothing: what the agent did before.
        #expect(tree.resolve("/files/picture.png", usePreset: false) == .failure(.notFound))
        #expect(WebPathResolver.resolve(encodedPath: "/files/picture.png", root: tree.item) == .failure(.notFound))
    }

    @Test func aRequestTheItemFolderAnswersIsNotPassedOn() throws {
        let tree = try Tree()
        let own = try tree.resolve("/files/own.txt").get()
        #expect(!own.fromPreset && own.file.path.hasSuffix("/items/100/files/own.txt"))
        let both = try tree.resolve("/files/both.txt").get()
        #expect(!both.fromPreset && both.file.path.hasSuffix("/items/100/files/both.txt"), "the item folder comes first")
        #expect(try String(contentsOf: both.file, encoding: .utf8) == "from the item")
        #expect(try tree.resolve("/index.html").get().fromPreset == false)
    }

    @Test func onlyWhatLiesUnderFilesIsEverAskedOfThePreset() throws {
        let tree = try Tree()
        // The preset's other files are not served: not its project, not a file beside `files`.
        for path in ["/project.json", "/secret.txt", "/files", "/files/", "/filesystem/picture.png", "/other/files/picture.png", "/files/deep", "/files/missing.png"] {
            #expect(tree.resolve(path) == .failure(.notFound), "\(path)")
        }
        #expect(WebPathResolver.isUnderFiles(encodedPath: "/files/a.png") && WebPathResolver.isUnderFiles(encodedPath: "/Files/a/b.png"))
        #expect(WebPathResolver.isUnderFiles(encodedPath: "/files%2Fa.png"), "decoded once, as the resolver reads it")
        for path in ["/files", "/files/", "/index.html", "/a/files/b", "/filesx/a", "files/a", "/%zz"] {
            #expect(!WebPathResolver.isUnderFiles(encodedPath: path), "\(path)")
        }
    }

    @Test func nothingEscapesEitherRoot() throws {
        let tree = try Tree()
        // `..` in every spelling, absolute paths, encoded separators, a broken escape, a control character.
        let refused = ["/files/../secret.txt", "/files/../../outside/secret.txt", "/files/%2e%2e/secret.txt", "/files/..%2fsecret.txt",
                       "/files%2F..%2Fsecret.txt", "/files/deep/../../secret.txt", "/files/..%5csecret.txt", "/%2Fetc/passwd",
                       "/files//etc/passwd", "/files/%2Fetc%2Fpasswd", "/files/a%00b", "/files/%zz"]
        for path in refused {
            switch tree.resolve(path) {
            case .success(let file): Issue.record("\(path) was answered with \(file.file.path)")
            case .failure(let error): #expect(error.status == 403 || error.status == 400 || error.status == 404, "\(path): \(error)")
            }
        }
        // A link inside the preset's files that leads out of them is refused, wherever it points:
        // outside both roots, to the preset's own folder, or to the item folder.
        let files = tree.presetFolder.appendingPathComponent("files")
        try FileManager.default.createSymbolicLink(at: files.appendingPathComponent("out.txt"),
                                                   withDestinationURL: tree.scratch.url.appendingPathComponent("outside/secret.txt"))
        try FileManager.default.createSymbolicLink(at: files.appendingPathComponent("up"), withDestinationURL: tree.presetFolder)
        try FileManager.default.createSymbolicLink(at: files.appendingPathComponent("outdir"),
                                                   withDestinationURL: tree.scratch.url.appendingPathComponent("outside"))
        for path in ["/files/out.txt", "/files/up/secret.txt", "/files/up/project.json", "/files/outdir/secret.txt"] {
            guard case .failure(let error) = tree.resolve(path) else { Issue.record("\(path) was answered"); continue }
            #expect(error.status == 403, "\(path): \(error)")
        }
        // A link that stays inside the files is followed, and the real path is what is opened.
        try FileManager.default.createSymbolicLink(at: files.appendingPathComponent("alias.png"), withDestinationURL: files.appendingPathComponent("picture.png"))
        #expect(try tree.resolve("/files/alias.png").get().file.lastPathComponent == "picture.png")
        // The same holds for the item folder, as before.
        try FileManager.default.createSymbolicLink(at: tree.item.appendingPathComponent("files/leak.txt"),
                                                   withDestinationURL: tree.scratch.url.appendingPathComponent("outside/secret.txt"))
        guard case .failure(let error) = tree.resolve("/files/leak.txt") else { Issue.record("the item's link was answered"); return }
        #expect(error.status == 403, "a request the item folder refuses is not passed on either")
    }

    @Test func aFilesFolderThatIsALinkIsNoRoot() throws {
        let tree = try Tree()
        let other = tree.scratch.url.appendingPathComponent("items/300", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: other.appendingPathComponent("files"),
                                                   withDestinationURL: tree.scratch.url.appendingPathComponent("outside"))
        let linked = WebPresetFiles(presetRoot: other)
        #expect(!linked.isServable)
        #expect(tree.resolve("/files/secret.txt", preset: linked) == .failure(.notFound))
        // A preset that holds values only (no `files`) serves nothing, and that is no error.
        let bare = tree.scratch.url.appendingPathComponent("items/400", isDirectory: true)
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        #expect(!WebPresetFiles(presetRoot: bare).isServable)
        #expect(tree.resolve("/files/picture.png", preset: WebPresetFiles(presetRoot: bare)) == .failure(.notFound))
        // A preset folder that does not exist at all.
        #expect(tree.resolve("/files/picture.png", preset: WebPresetFiles(presetRoot: tree.scratch.url.appendingPathComponent("nowhere"))) == .failure(.notFound))
    }

    @Test func thePresetRootMayBeTheFilesFolderItself() throws {
        let tree = try Tree()
        let inner = tree.presetFolder.appendingPathComponent("files", isDirectory: true)
        let named = WebPresetFiles(presetRoot: inner)
        #expect(named.filesFolder.path == inner.standardizedFileURL.path && named.isServable)
        #expect(try tree.resolve("/files/picture.png", preset: named).get().fromPreset)
        #expect(tree.resolve("/files/../secret.txt", preset: named) != .success(WebFile(file: tree.presetFolder.appendingPathComponent("secret.txt"), fromPreset: true)))
        // The usual reading: the folder that holds `files`.
        #expect(tree.preset.filesFolder.path == inner.standardizedFileURL.path)
    }

    @Test func theURLFormChecksTheOriginFirst() throws {
        let tree = try Tree()
        let identity = WebItemIdentity(itemKey: "100", runtimeDirectory: tree.scratch.url)
        let url = try #require(identity.url(forRelativePath: ["files", "picture.png"]))
        #expect(try WebPathResolver.resolve(url: url, identity: identity, root: tree.item, preset: tree.preset).get().fromPreset)
        #expect(WebPathResolver.resolve(url: url, identity: identity, root: tree.item) == .failure(.notFound), "the form without a preset is as before")
        let other = WebItemIdentity(itemKey: "999", runtimeDirectory: tree.scratch.url)
        let foreign = try #require(other.url(forRelativePath: ["files", "picture.png"]))
        guard case .failure(let error) = WebPathResolver.resolve(url: foreign, identity: identity, root: tree.item, preset: tree.preset) else {
            Issue.record("another origin was answered")
            return
        }
        #expect(error.status == 403)
    }
}

@Suite("Increment 11: the Steam row helper")
struct SteamRowTests {
    // MARK: The helper's JSON

    @Test func theHelpersObjectIsRead() throws {
        let text = #"{"installed": true, "patched": true, "steamRunning": false, "changeNumber": 123456, "launcher": "written", "result": "patched", "detail": null, "backup": "/support/steam-backup/appinfo-x.vdf"}"#
        let said = try SteamRowHelperOutput.parse(Data(text.utf8)).get()
        #expect(said == SteamRowHelperOutput(installed: true, patched: true, steamRunning: false, changeNumber: 123456, launcher: "written",
                                             result: "patched", detail: nil))
        // A line before the object and a newline after it are tolerated.
        let noisy = "warning: something\n" + #"{"installed":false,"patched":false,"steamRunning":true,"changeNumber":null,"launcher":"missing","result":"steam-running","detail":"the client runs","backup":null}"# + "\n"
        let second = try SteamRowHelperOutput.parse(Data(noisy.utf8)).get()
        #expect(second.result == "steam-running" && second.detail == "the client runs" && second.changeNumber == nil && second.steamRunning)
        // A detail with a line break cannot break a log line or the menu.
        let multi = try SteamRowHelperOutput.parse(Data(#"{"installed":true,"patched":false,"steamRunning":false,"result":"failed","detail":"a\nb"}"#.utf8)).get()
        #expect(multi.detail == "a\\nb")
    }

    @Test func outputThatIsNotTheObjectIsAFailureNeverACrash() {
        let bad = ["", "patched", "{", "[]", "{}", #"{"installed":1,"patched":true,"steamRunning":false,"result":"ok"}"#,
                   #"{"installed":true,"patched":true,"steamRunning":false}"#, #"{"installed":true,"patched":true,"steamRunning":false,"result":7}"#,
                   #"{"installed":"yes","patched":true,"steamRunning":false,"result":"ok"}"#, "}{", String(repeating: "x", count: 200_000)]
        for text in bad {
            guard case .failure(let failure) = SteamRowHelperOutput.parse(Data(text.utf8)) else { Issue.record("\(text.prefix(40)) was read"); continue }
            #expect(failure.message.hasPrefix("the row helper's output cannot be read"))
        }
    }

    // MARK: When it runs

    @Test func itRunsAtTheStartAndAfterTheLastClientProcessEndsAtMostOnceAMinute() {
        var schedule = SteamRowSchedule()
        #expect(SteamRowSchedule.minimumInterval == 60 && SteamRowSchedule.pollInterval <= 10)
        // At the start, whatever the client does.
        schedule.observe(steamRunning: true)
        #expect(schedule.shouldRun(at: 1000))
        schedule.began(at: 1000)
        #expect(schedule.delay(at: 1001) == nil, "a run is under way")
        schedule.ended()
        // Nothing asks again by itself: not a minute later, not an hour later.
        for time in [1001.0, 1060, 1061, 5000] {
            schedule.observe(steamRunning: true)
            #expect(schedule.delay(at: time) == nil, "no loop at \(time)")
        }
        // The client ends ten seconds after the run: the next run waits for the minute to be over.
        schedule.observe(steamRunning: false)
        #expect(schedule.delay(at: 1010) == 50 && !schedule.shouldRun(at: 1010))
        #expect(schedule.delay(at: 1059.5) == 0.5)
        #expect(schedule.shouldRun(at: 1060))
        schedule.began(at: 1060)
        schedule.ended()
        // It stays gone: one run for one end.
        schedule.observe(steamRunning: false)
        #expect(schedule.delay(at: 2000) == nil)
        // Started and ended again long after: at once.
        schedule.observe(steamRunning: true)
        #expect(schedule.delay(at: 2100) == nil, "a client that starts makes no run due")
        schedule.observe(steamRunning: false)
        #expect(schedule.delay(at: 2200) == 0)
        // The client ends while the helper runs: one more run when that one is over, a minute after its start.
        schedule.began(at: 2200)
        schedule.observe(steamRunning: true)
        schedule.observe(steamRunning: false)
        #expect(schedule.delay(at: 2201) == nil)
        schedule.ended()
        #expect(schedule.delay(at: 2205) == 55)
    }

    /// Review of increment 11: the client ended, a run was due when the minute is over, and the
    /// client was back before that. The run would only hear `steam-running`.
    @Test func aClientThatIsBackBeforeTheDelayedRunTakesTheRunBack() {
        var schedule = SteamRowSchedule()
        schedule.observe(steamRunning: true)
        #expect(schedule.shouldRun(at: 1000), "the run of the start is made while a client runs")
        schedule.began(at: 1000)
        schedule.ended()
        schedule.observe(steamRunning: false)
        #expect(schedule.delay(at: 1005) == 55)
        schedule.observe(steamRunning: true)
        #expect(schedule.delay(at: 1005.5) == nil && schedule.delay(at: 1060) == nil && !schedule.due, "the client runs again: no run")
        // Its next end makes a run due again, at once when the minute is over.
        schedule.observe(steamRunning: false)
        #expect(schedule.delay(at: 1070) == 0)
        schedule.began(at: 1070)
        // It ends and is back while the helper runs: nothing is due when the helper has ended.
        schedule.observe(steamRunning: true)
        schedule.observe(steamRunning: false)
        schedule.observe(steamRunning: true)
        schedule.ended()
        #expect(schedule.delay(at: 2000) == nil)
        // Before the first run a client that runs takes nothing back.
        var fresh = SteamRowSchedule()
        fresh.observe(steamRunning: false)
        fresh.observe(steamRunning: true)
        #expect(fresh.shouldRun(at: 0))
    }

    @Test func aClientThatNeverRanMakesOnlyTheRunOfTheStart() {
        var schedule = SteamRowSchedule(minimumInterval: 1)
        schedule.observe(steamRunning: false)
        #expect(schedule.shouldRun(at: 0))
        schedule.began(at: 0)
        schedule.ended()
        for time in stride(from: 1.0, to: 600, by: 5) {
            schedule.observe(steamRunning: false)
            #expect(schedule.delay(at: time) == nil)
        }
    }

    // MARK: Which helper, and whether at all

    @Test func onlyTheOwnersAgentRunsTheHelperNextToItselfAgainstTheRealSteam() {
        let agent = URL(fileURLWithPath: "/Applications/Driftglass.app/Contents/Helpers/driftglass-agent")
        let beside = "/Applications/Driftglass.app/Contents/Helpers/driftglass-steamrow"
        // The owner's agent: nothing in the environment changes what it runs.
        let hostile = [SteamRowHelper.helperVariable: "/tmp/other", SteamRowHelper.rootVariable: "/tmp/root",
                       SteamRowHelper.intervalVariable: "1", SteamRowHelper.processesVariable: "3"]
        for hooks in [false, true] {
            let own = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: true, testHooks: hooks, environment: hostile)
            #expect(own.executable?.path == beside && own.arguments == ["patch", "--if-needed", "--json"])
            #expect(!own.injectedProcesses && own.minimumInterval == 60 && own.reason == nil)
        }
        #expect(SteamRowHelper.executableName == "driftglass-steamrow")
        // Any other agent runs no helper and says why.
        let other = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: false, environment: [:])
        #expect(other.executable == nil && other.reason?.contains("does not touch Steam") == true && !other.injectedProcesses)
        // The helper-path override counts only in the test mode.
        let ignored = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: false,
                                          environment: [SteamRowHelper.helperVariable: "/tmp/fake", SteamRowHelper.intervalVariable: "1"])
        #expect(ignored.executable == nil && ignored.minimumInterval == 60)
        let test = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: true,
                                       environment: [SteamRowHelper.helperVariable: "/tmp/fake", SteamRowHelper.intervalVariable: "1",
                                                     SteamRowHelper.processesVariable: "2"])
        #expect(test.executable?.path == "/tmp/fake" && test.injectedProcesses && test.initialProcesses == 2)
        #expect(test.minimumInterval == 1 && test.pollInterval == 0.25 && test.arguments == ["patch", "--if-needed", "--json"])
        // A test agent without a helper of its own still never reads the real process list.
        let hooksOnly = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: true, environment: [:])
        #expect(hooksOnly.executable == nil && hooksOnly.injectedProcesses)
        // A fake Steam root: the helper next to the agent, told the root.
        let rooted = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: false,
                                         environment: [SteamRowHelper.rootVariable: "/tmp/fake-steam"])
        #expect(rooted.executable?.path == beside && rooted.arguments == ["patch", "--steam-root", "/tmp/fake-steam", "--if-needed", "--json"])
        #expect(SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: false,
                                    environment: [SteamRowHelper.rootVariable: "relative"]).executable == nil)
        // Values out of range are ignored.
        let odd = SteamRowHelper.plan(agentExecutable: agent, defaultRuntime: false, testHooks: true,
                                      environment: [SteamRowHelper.intervalVariable: "0", SteamRowHelper.processesVariable: "-1"])
        #expect(odd.minimumInterval == 60 && odd.initialProcesses == 0)
    }

    // MARK: Running it (a script the test writes; never the real helper, never the real Steam)

    func script(_ scratch: Scratch, _ name: String, _ body: String) throws -> URL {
        let url = try scratch.write(name, "#!/bin/sh\n" + body + "\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func aRunCollectsTheObjectAndTheExitStatus() throws {
        let scratch = try Scratch()
        let helper = try script(scratch, "driftglass-steamrow", """
        echo "$@" > "\(scratch.url.path)/arguments"
        echo '{"installed":true,"patched":true,"steamRunning":false,"changeNumber":7,"launcher":"present","result":"already","detail":null,"backup":null}'
        exit 0
        """)
        let outcome = SteamRowRunner.run(executable: helper, arguments: SteamRowHelper.arguments, timeout: 10)
        #expect(outcome.exit == 0 && !outcome.timedOut && outcome.startError == nil)
        #expect(try String(contentsOf: scratch.url.appendingPathComponent("arguments"), encoding: .utf8) == "patch --if-needed --json\n")
        var status = SteamRowStatus(steamRunning: true, runs: 1, running: true)
        status.record(outcome)
        #expect(status.installed && status.patched && status.lastResult == "already" && status.lastDetail == nil && status.lastExit == 0)
        #expect(status.launcher == "present" && status.changeNumber == 7 && !status.running)
        #expect(status.steamRunning, "whether a client runs is the agent's own look, not the helper's word")
    }

    @Test func theHelpersRefusalsAreStateWithTheirExitStatus() throws {
        let scratch = try Scratch()
        let cases: [(Int32, String, Bool)] = [(3, "steam-running", true), (4, "not-installed", false), (5, "format-changed", true), (1, "failed", true)]
        for (exit, result, installed) in cases {
            let helper = try script(scratch, "helper-\(exit)", """
            echo '{"installed":\(installed),"patched":false,"steamRunning":\(exit == 3),"changeNumber":null,"launcher":"missing","result":"\(result)","detail":"because","backup":null}'
            exit \(exit)
            """)
            var status = SteamRowStatus(installed: true, patched: true)
            status.record(SteamRowRunner.run(executable: helper, arguments: [], timeout: 10))
            #expect(status.lastResult == result && status.lastDetail == "because" && status.lastExit == Int(exit))
            #expect(status.installed == installed && !status.patched)
        }
    }

    @Test func aHelperThatFailsOrHangsOrIsMissingIsStateToo() throws {
        let scratch = try Scratch()
        // Prints nothing that can be read.
        let garbage = try script(scratch, "garbage", "echo 'Segmentation fault'\nexit 139")
        var status = SteamRowStatus(installed: true, patched: true, lastResult: "already")
        status.record(SteamRowRunner.run(executable: garbage, arguments: [], timeout: 10))
        #expect(status.lastResult == SteamRowResult.helperFailed && status.lastDetail?.contains("exit status 139") == true)
        #expect(status.installed && status.patched, "what the last readable run said stays")
        // Hangs: ended after the limit, well before its own end.
        let hanging = try script(scratch, "hanging", "exec sleep 30")
        let began = Date()
        let outcome = SteamRowRunner.run(executable: hanging, arguments: [], timeout: 0.5)
        #expect(outcome.timedOut && Date().timeIntervalSince(began) < 10)
        status.record(outcome, limit: 0.5)
        #expect(status.lastResult == SteamRowResult.helperFailed && status.lastDetail?.contains("was ended") == true)
        // Hangs with a child that keeps its output open: the run still ends.
        let child = try script(scratch, "with-child", "sleep 6 &\nexec sleep 30")
        let second = Date()
        #expect(SteamRowRunner.run(executable: child, arguments: [], timeout: 0.5).timedOut)
        #expect(Date().timeIntervalSince(second) < 5, "it does not wait for the child that holds the output open")
        // Cannot be started at all.
        let missing = SteamRowRunner.run(executable: scratch.url.appendingPathComponent("nothing-here"), arguments: [], timeout: 5)
        #expect(missing.exit == nil && missing.startError != nil)
        status.record(missing)
        #expect(status.lastResult == SteamRowResult.helperFailed && status.lastDetail?.hasPrefix("the row helper could not be started") == true)
        #expect(status.lastExit == nil)
        // A lot of output is cut, not kept.
        let loud = try script(scratch, "loud", "yes 0123456789 | head -c 400000\nexit 0")
        let much = SteamRowRunner.run(executable: loud, arguments: [], timeout: 10)
        #expect(much.exit == 0 && much.output.count <= SteamRowHelperOutput.maximumBytes)
    }

    @Test func processesAreCountedByTheirExactName() {
        // Our own process, by its own name: the list is read with libproc and compared exactly.
        let own = ProcessInfo.processInfo.processName
        #expect(ProcessList.count(named: own) >= 1, "\(own)")
        #expect(ProcessList.count(named: "no-such-process-\(UUID().uuidString.prefix(8))") == 0)
        #expect(ProcessList.count(named: String(own.dropLast())) == 0 || own.count < 2, "a prefix is no match")
        #expect(ProcessList.steamClient == "steam_osx")
    }
}
