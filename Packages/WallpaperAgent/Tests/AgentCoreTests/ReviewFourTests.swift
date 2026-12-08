import Foundation
import Testing
@testable import AgentCore

/// Regression tests for the review of increment 4's second agent stage: the request line of a
/// large playlist, the shuffled order after `previous` and after a new list, the sound of a
/// playlist item, and the Russian menu after a failure.
@Suite("Increment 4 review fixes")
struct ReviewFourTests {
    static let start = PlaylistClockReading(wall: 1_800_000_000, monotonic: 5_000)

    static func spec(count: Int, keys: [String]? = nil) -> PlaylistSpec {
        let keys = keys ?? (0..<count).map { "k\($0)" }
        return PlaylistSpec(name: "P", items: keys.map { PlaylistItem(key: $0, path: "/w/\($0)") }, order: .shuffle)
    }

    // MARK: A playlist of 500 items in one line

    /// What the window app sends: `JSONSerialization` with its default escaping of `/`, keys
    /// `local-<UUID>`, library paths, every option and a dozen property values on every item.
    static func appLine(items count: Int) throws -> String {
        let library = "/Users/someone/Library/Application Support/Driftglass/library/items"
        let items: [[String: Any]] = (0..<count).map { index in
            let key = "local-\(UUID().uuidString)"
            var properties: [String: Any] = [:]
            for property in 0..<12 { properties["property\(property)"] = property % 2 == 0 ? "0.2 0.4 0.6" : Double(property) * 1.5 }
            return ["key": key, "path": "\(library)/\(key)", "muted": index % 2 == 0, "allowNetwork": false, "engine": "wm",
                    "properties": properties,
                    "options": ["volume": 0.75, "rate": 1.25, "scaling": "fit", "background": "0.1 0.2 0.3", "flip": true, "fps": 24]]
        }
        let request: [String: Any] = ["request": "set-playlist", "display": 1,
                                      "playlist": ["name": "Все обои", "items": items, "order": "shuffle", "mode": "timer",
                                                   "interval": 600, "transition": "fade", "transitionSeconds": 1.5]]
        return String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
    }

    @Test func aPlaylistOfFiveHundredItemsInTheAppsEncodingIsOneAcceptedLine() throws {
        let line = try Self.appLine(items: PlaylistSpec.maximumItems)
        #expect(line.contains(#"\/Library\/Application Support"#), "slashes are escaped as the app's encoder does")
        let bytes = line.utf8.count
        #expect(bytes > 64 * 1024, "the old limit of 64 KiB was below this: \(bytes) bytes")
        #expect(bytes < ControlRequest.maxLineBytes, "\(bytes) bytes")
        print("MEASURE a set-playlist of \(PlaylistSpec.maximumItems) items with options and 12 properties each is \(bytes) bytes")
        guard case .setPlaylist(let spec, let display) = try ControlRequest.parse(line: line).get() else {
            Issue.record("not read as set-playlist")
            return
        }
        #expect(display == 1 && spec.items.count == PlaylistSpec.maximumItems, "1000 since round 2 of 1.0.0")
        #expect(spec.items.allSatisfy { $0.key.hasPrefix("local-") && $0.path.contains("/Library/Application Support/") })
        #expect(spec.items[0].options.fps == 24 && spec.items[0].properties.count == 12 && spec.items[0].engine == "wm")
    }

    @Test func aLongLineArrivesWholeThroughTheSocket() async throws {
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("dgr\(UInt32.random(in: 0...UInt32.max))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("s").path
        let server = ControlSocketServer(path: path) { line in
            switch ControlRequest.parse(line: line) {
            case .success(.setPlaylist(let spec, _)): return "OK \(spec.items.count)"
            case .success: return "OTHER"
            case .failure(let error): return "ERR \(error.message)"
            }
        }
        try server.start()
        defer { server.stop() }
        let line = try Self.appLine(items: PlaylistSpec.maximumItems)
        let started = Date()
        let reply = try ControlSocketClient.roundTrip(line: line, socketPath: path, timeout: 30)
        #expect(reply == "OK \(PlaylistSpec.maximumItems)")
        #expect(Date().timeIntervalSince(started) < 10, "the line is read in one pass")
    }

    // MARK: Shuffle and previous

    /// From the first item, `previous` k times, then `next` until as many items as the list has
    /// have shown: every item has shown once. The reviewer's case is k = 1 with three items
    /// (set, previous, next, next must give the unseen item).
    @Test func previousAtTheStartOfARoundStillShowsEveryItemBeforeAnyRepeats() {
        for count in [2, 3, 4, 7] {
            for back in 1..<count {
                for seed in UInt64(1)...30 {
                    var runner = PlaylistRunner(spec: Self.spec(count: count), at: Self.start, seed: seed)
                    runner.shown()
                    var shown = [runner.current]
                    for _ in 0..<back {
                        shown.append(runner.step(.previous))
                        runner.shown()
                    }
                    // Forward again over what previous went back, then the rest of the round.
                    var forward: [Int] = []
                    for _ in 0..<(count - 1) {
                        forward.append(runner.step(.next))
                        runner.shown()
                    }
                    let distinct = Set(shown + forward)
                    #expect(distinct.count == count, "count \(count), back \(back), seed \(seed): \(shown) then \(forward)")
                    // next first retraces what previous went back over, nearest first.
                    #expect(Array(forward.prefix(back)) == Array(shown.dropLast().reversed()), "\(shown) then \(forward)")
                    for index in 1..<forward.count { #expect(forward[index] != forward[index - 1]) }
                }
            }
        }
    }

    @Test func previousPastTheHistoryInTheMiddleOfARoundTakesAnItemTheRoundHasNotHad() {
        for seed in UInt64(1)...30 {
            var runner = PlaylistRunner(spec: Self.spec(count: 5), at: Self.start, seed: seed)
            runner.shown()
            let first = runner.current
            let second = runner.step(.next); runner.shown()
            let backToFirst = runner.step(.previous); runner.shown()
            #expect(backToFirst == first)
            let before = runner.step(.previous); runner.shown()
            #expect(before != first && before != second, "seed \(seed): an item the round has not had")
            var later: [Int] = []
            for _ in 0..<4 { later.append(runner.step(.next)); runner.shown() }
            #expect(Array(later.prefix(2)) == [first, second], "seed \(seed): \(later)")
            #expect(Set([first, second, before] + later) == Set(0..<5), "seed \(seed): \(before) \(later)")
        }
    }

    @Test func theReviewersSequenceThroughFiveChangesShowsEveryItem() {
        // Three items, manual: set, previous, next, next, next. The old code gave "B A B A B".
        for seed in UInt64(1)...60 {
            var runner = PlaylistRunner(spec: Self.spec(count: 3), at: Self.start, seed: seed)
            runner.shown()
            var shown = [runner.current]
            shown.append(runner.step(.previous)); runner.shown()
            for _ in 0..<3 { shown.append(runner.step(.next)); runner.shown() }
            #expect(Set(shown.prefix(4)) == Set(0..<3), "seed \(seed): \(shown)")
            for index in 1..<shown.count { #expect(shown[index] != shown[index - 1], "seed \(seed): \(shown)") }
        }
    }

    // MARK: Shuffle and a new list

    /// The app sends the list again at every edit: the round goes on, it does not start again.
    @Test func aNewListWithTheShowingItemContinuesTheShuffledRound() {
        let reading = Self.start
        for seed in UInt64(1)...30 {
            var runner = PlaylistRunner(spec: Self.spec(count: 6), at: reading, seed: seed)
            runner.shown()
            var had = [runner.currentItem.key]
            for _ in 0..<2 { runner.step(.next); runner.shown(); had.append(runner.currentItem.key) }
            // The same list again.
            let kept1 = runner.replace(with: Self.spec(count: 6), at: reading)
            #expect(kept1)
            #expect(runner.currentItem.key == had.last)
            var rest: [String] = []
            for _ in 0..<3 { runner.step(.next); runner.shown(); rest.append(runner.currentItem.key) }
            #expect(Set(had + rest).count == 6, "seed \(seed): \(had) then \(rest)")

            // A list with one key removed that the round has not had and one added: the round
            // goes on over what is left of it and the new one.
            var again = PlaylistRunner(spec: Self.spec(count: 6), at: reading, seed: seed)
            again.shown()
            var shown = [again.currentItem.key]
            for _ in 0..<2 { again.step(.next); again.shown(); shown.append(again.currentItem.key) }
            let unseen = (0..<6).map { "k\($0)" }.filter { !shown.contains($0) }
            let removed = unseen[0]
            var keys = (0..<6).map { "k\($0)" }.filter { $0 != removed }
            keys.insert("new", at: 2)
            let kept2 = again.replace(with: Self.spec(count: 6, keys: keys), at: reading)
            #expect(kept2)
            #expect(again.currentItem.key == shown.last && again.round.count == 6 && Set(again.round) == Set(0..<6))
            var after: [String] = []
            for _ in 0..<3 { again.step(.next); again.shown(); after.append(again.currentItem.key) }
            #expect(Set(after) == Set(unseen.dropFirst() + ["new"]), "seed \(seed): had \(shown), then \(after)")
        }
    }

    @Test func aNewListWithoutTheShowingItemOrFromSequenceStartsARound() {
        var runner = PlaylistRunner(spec: Self.spec(count: 4), at: Self.start, seed: 5)
        runner.shown()
        runner.step(.next); runner.shown()
        var other = Self.spec(count: 3, keys: ["x", "y", "z"])
        other.start = 2
        let kept3 = runner.replace(with: other, at: Self.start)
        #expect(!kept3)
        #expect(runner.current == 2 && runner.round.first == 2 && runner.position == 0)
        var sequence = PlaylistRunner(spec: PlaylistSpec(name: "S", items: Self.spec(count: 4).items), at: Self.start, seed: 5)
        sequence.shown()
        sequence.step(.next); sequence.shown()
        let kept4 = sequence.replace(with: Self.spec(count: 4), at: Self.start)
        #expect(kept4)
        #expect(sequence.round.first == sequence.current && sequence.position == 0)
    }

    // MARK: The sound of a playlist item

    @Test func theSoundOfThePlaylistItemThatShowsIsKeptWithTheItem() throws {
        var runner = PlaylistRunner(spec: PlaylistSpec(name: "P", items: [PlaylistItem(key: "a", path: "/a", muted: false),
                                                                           PlaylistItem(key: "b", path: "/b", muted: false)]),
                                    at: Self.start, seed: 1)
        runner.shown()
        let kept5 = runner.setMuted(true, key: "a")
        #expect(kept5)
        #expect(runner.spec.items[0].muted && !runner.spec.items[1].muted)
        let kept6 = runner.setMuted(true, key: "nobody")
        #expect(!kept6)
        let saved = try JSONDecoder().decode(PlaylistRunner.self, from: JSONEncoder().encode(runner))
        #expect(saved.spec.items[0].muted)
    }

    // MARK: An item that is lost after it showed

    @Test func itemsLostAfterTheyShowedAreAllInTheFailures() {
        var runner = PlaylistRunner(spec: PlaylistSpec(name: "P", items: Self.spec(count: 3).items), at: Self.start, seed: 1)
        runner.shown()
        runner.lostAfterShowing(code: "renderer-failed", error: "gave up")
        #expect(runner.showingKey == nil && !runner.roundFailed)
        runner.step(.next); runner.shown()
        runner.lostAfterShowing(code: "renderer-failed", error: "gave up")
        runner.step(.next); runner.shown()
        #expect(runner.failures.map(\.key) == ["k0", "k1"], "both losses are in the last round")
        runner.lostAfterShowing(code: "renderer-failed", error: "gave up")
        #expect(runner.failures.map(\.key) == ["k0", "k1", "k2"])
        // The item comes round again and shows: it leaves the list.
        runner.step(.next); runner.shown()
        #expect(runner.failures.map(\.key) == ["k1", "k2"])
    }

    // MARK: The menu after a failure

    static func display(wallpaper: WallpaperState? = nil, error: String? = nil, errorCode: String? = nil,
                        playlist: PlaylistState? = nil) -> DisplayState {
        var state = DisplayState(id: 1, uuid: "U", name: "Built-in", pointWidth: 1470, pointHeight: 956, layerScale: 1.74,
                                 layerPixelWidth: 2559, layerPixelHeight: 1664, windowNumber: 7, windowVisible: wallpaper != nil,
                                 wallpaper: wallpaper, playing: false, pauseReasons: [], error: error, playlist: playlist)
        state.errorCode = errorCode
        return state
    }

    static func agentState(_ display: DisplayState) -> AgentState {
        AgentState(pid: 1, level: "desktop", levelValue: -2147483623, displays: [display], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0))
    }

    @Test func theMenuSaysWhatWentWrongInRussianAndKeepsTheDetailAsATooltip() {
        let english = "the wallpaper failed again after 2 rebuilds within 10 minutes (the scene host crashed with signal 9); it was stopped"
        let plainState = Self.agentState(Self.display(error: english, errorCode: "renderer-failed"))
        let plain = StatusMenu.entries(state: plainState, appBundle: nil)
        #expect(plain[0].title == "Ошибка: обои не запустились или перестали работать")
        #expect(StatusMenu.details(plainState) == [MenuText.noWallpaper, "Ошибка: обои не запустились или перестали работать (" + english + ")"])
        #expect(plain[0].detail?.contains(english) == true, "the agent's own text is the tooltip")
        #expect(!plain.contains { $0.title.contains("rebuilds") }, "no English in the menu's titles")

        let playlist = PlaylistState(name: "Вечер", count: 3, index: 1, key: nil, order: "shuffle", mode: "manual", interval: nil,
                                     times: nil, transition: "fade", transitionSeconds: 1, nextChangeSeconds: nil,
                                     failures: [PlaylistState.ItemFailure(key: "k1", code: "scene-load-failed", error: "x")])
        let failedState = Self.agentState(Self.display(error: "no item of the playlist «Вечер» could be shown (k1: x)",
                                                        errorCode: "scene-load-failed", playlist: playlist))
        let failed = StatusMenu.entries(state: failedState, appBundle: nil)
        #expect(failed[0].title == "Ошибка: сцену не удалось загрузить", "\(failed.map(\.title))")
        let lines = StatusMenu.details(failedState)
        #expect(lines.first == "Плейлист не смог показать обои: видны системные обои" && lines.last == "Плейлист «Вечер»: 2 из 3", "\(lines)")
        #expect(failed.contains { $0.action == "next" }, "the playlist can still step")

        // An unknown code, or none, still gives a Russian sentence.
        let unknown = StatusMenu.entries(state: Self.agentState(Self.display(error: "something new", errorCode: "brand-new")), appBundle: nil)
        #expect(unknown[0].title == "Ошибка: обои не удалось показать" && unknown[0].detail?.contains("something new") == true)
        let none = StatusMenu.entries(state: Self.agentState(Self.display(error: "older agent")), appBundle: nil)
        #expect(none[0].title == "Ошибка: обои не удалось показать")
        // Every code the agent has gets a sentence of its own or the general one, never English.
        for code in ErrorCode.allCases {
            // "Wallpaper Engine" is a name; nothing else in Latin letters.
            let sentence = MenuText.error(code: code.rawValue)
            let words = sentence.replacingOccurrences(of: "Wallpaper Engine", with: "")
            #expect(!sentence.isEmpty && words.range(of: "[A-Za-z]", options: .regularExpression) == nil, "\(code): \(sentence)")
        }
    }
}
