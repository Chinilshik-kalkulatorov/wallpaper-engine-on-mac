import Foundation
import Testing
@testable import DriftglassCore

// What the review of the finishing round of increment 4 found, each as a test that failed before
// its fix: the stale playlist copy of another display taking a sound choice back, a handover
// that fell between a change in the agent's menu and the next look, a rename swallowed by the
// regular look, and a rule the agent reports although it does not list the rule's capability.

/// An agent in memory with two displays. As the real agent, every display has a runner of its
/// own with its own copy of the playlist: `mute` (the request and the menu) is written into the
/// copy of the display that shows the item, and a `set-playlist` leaves a showing wallpaper
/// untouched when its key is in the new list.
final class TwoDisplayAgent: AgentTransport, @unchecked Sendable {
    private struct Screen {
        var list: [String: Any]?
        var index = 0
        var shown: (source: String, key: String?, muted: Bool)?

        var items: [[String: Any]] { list?["items"] as? [[String: Any]] ?? [] }

        mutating func show(_ place: Int) {
            let item = items[place]
            shown = (item["path"] as? String ?? "", item["key"] as? String, item["muted"] as? Bool ?? true)
            index = place
        }

        mutating func setMuted(_ muted: Bool) {
            guard var now = shown else { return }
            now.muted = muted
            shown = now
            // Written into the playlist item that shows, in this display's copy only.
            guard var copy = list, var all = copy["items"] as? [[String: Any]], index < all.count, all[index]["key"] as? String == now.key else { return }
            all[index]["muted"] = muted
            copy["items"] = all
            list = copy
        }
    }

    private let lock = NSLock()
    private var screens: [UInt32: Screen] = [1: Screen(), 2: Screen()]
    private var requests: [String] = []
    /// Requests this agent refuses, by name and display.
    var refusedPlaylistOn: Set<UInt32> = []

    /// Request lines other than `status`.
    var actions: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requests.filter { !$0.contains("\"status\"") }
    }

    func lines(named name: String) -> [String] { actions.filter { $0.contains("\"request\":\"\(name)\"") } }

    /// «Звук» of the agent's menu-bar item: every wallpaper that shows.
    func menuSound(on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        for id in screens.keys { screens[id]?.setMuted(!on) }
    }

    /// A change of the playlist that falls due on one display: its next item, from its own copy.
    func moveOn(display: UInt32) {
        lock.lock()
        defer { lock.unlock() }
        guard var screen = screens[display], !screen.items.isEmpty else { return }
        screen.show((screen.index + 1) % screen.items.count)
        screens[display] = screen
    }

    /// The key and the sound of what a display shows.
    func shown(_ display: UInt32) -> (key: String?, muted: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        return screens[display]?.shown.map { ($0.key, $0.muted) }
    }

    /// What the playlist copy of a display holds for an item.
    func copyMuted(display: UInt32, key: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return screens[display]?.items.first { $0["key"] as? String == key }?["muted"] as? Bool
    }

    func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request.line)
        let object = (try? JSONSerialization.jsonObject(with: Data(request.line.utf8))) as? [String: Any] ?? [:]
        let named = (object["display"] as? NSNumber).map { UInt32(truncating: $0) }
        let targets = named.map { [$0] } ?? screens.keys.sorted()
        var failure: String?
        var code: String?
        switch request.name {
        case "set-playlist":
            let list = object["playlist"] as? [String: Any] ?? [:]
            let items = list["items"] as? [[String: Any]] ?? []
            for id in targets {
                guard var screen = screens[id] else { continue }
                if refusedPlaylistOn.contains(id) {
                    (failure, code) = ("the display is busy", "busy")
                    continue
                }
                let current = screen.list == nil ? nil : screen.shown?.key
                screen.list = list
                if let current, let place = items.firstIndex(where: { $0["key"] as? String == current }) {
                    // The showing wallpaper is left untouched; only the copy is replaced.
                    screen.index = place
                } else {
                    screen.show(0)
                }
                screens[id] = screen
            }
        case "next", "previous":
            for id in targets {
                guard var screen = screens[id], !screen.items.isEmpty else { continue }
                screen.show((screen.index + (request.name == "next" ? 1 : screen.items.count - 1)) % screen.items.count)
                screens[id] = screen
            }
        case "mute":
            for id in targets { screens[id]?.setMuted(object["muted"] as? Bool ?? true) }
        case "set":
            for id in targets { screens[id] = Screen(list: nil, index: 0, shown: (object["path"] as? String ?? "", nil, object["muted"] as? Bool ?? true)) }
        case "stop":
            for id in targets { screens[id] = Screen() }
        default:
            break
        }
        let displays = screens.keys.sorted().map { id -> DisplayInfo in
            let screen = screens[id] ?? Screen()
            let wallpaper = screen.shown.map { shown -> WallpaperInfo in
                var info = WallpaperInfo(source: shown.source, kind: "video", title: URL(fileURLWithPath: shown.source).lastPathComponent, muted: shown.muted)
                if screen.list != nil { info.playlistKey = shown.key }
                return info
            }
            var display = DisplayInfo(id: id, name: "Display \(id)", pointWidth: 1470, pointHeight: 956, playing: wallpaper != nil, pauseReasons: [],
                                      wallpaper: wallpaper, error: nil)
            if let list = screen.list {
                display.playlist = PlaylistStatus(name: list["name"] as? String ?? "", count: screen.items.count, index: screen.index,
                                                  key: screen.items[screen.index]["key"] as? String, mode: list["mode"] as? String)
            }
            return display
        }
        let state = AgentSnapshot(version: 2, pid: 4343, footprintBytes: 20 << 20, uptimeSeconds: 5, displays: displays, capabilities: finishingRound)
        return AgentReply(ok: failure == nil, error: failure, state: state, code: code)
    }
}

/// The library of the other model tests (the wallpapers 100, 200 and 300) in front of the agent
/// with two displays, with the playlist «Вечер» (100, 300) playing on both: display 1 shows 100,
/// display 2 shows 300.
@MainActor
struct TwoDisplayFixture {
    let sandbox: Sandbox
    let world: LibraryWorld
    let agent = TwoDisplayAgent()
    let model: AppModel

    init() async throws {
        sandbox = try Sandbox()
        world = LibraryWorld(sandbox: sandbox)
        let ocean = try world.videoItem("sources/100", title: "Океан")
        let city = try world.videoItem("sources/200", title: "Город")
        let stock = try world.videoItem("sources/300", title: "Stock")
        _ = world.service.importPaths([ocean.path, city.path, stock.path])
        model = AppModel(paths: sandbox.paths, transport: agent, jobs: FakeJobs(agent: FakeAgent()), library: world.service, pollInterval: 0.01, startTimeout: 0.3)
        // Written for the default of increments 3 to 10 (a wallpaper without a saved choice is
        // silent); rule 8 of increment 11 has its own tests (SoundDefaultTests).
        model.soundDefault = .silent
        await model.start(startAgent: false)
        await model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await model.execute(.assignPlaylist("Вечер", display: nil))
        agent.moveOn(display: 2)
        await model.poll(includeJob: false)
    }

    func soundOn(_ key: String) throws -> Bool? { try world.service.savedSettings(key: key).soundOn }
}

@Suite @MainActor struct ReviewFinishSeveralDisplaysTests {
    // High: the other display's stale playlist copy took the owner's menu choice back.
    @Test func theMenuChoiceSurvivesWhenEachDisplayMovesOnToTheOthersWallpaper() async throws {
        let fixture = try await TwoDisplayFixture()
        defer { fixture.sandbox.remove() }
        let (model, agent) = (fixture.model, fixture.agent)
        #expect(agent.shown(1)?.key == "100" && agent.shown(2)?.key == "300" && model.displays.map(\.playlist?.name) == ["Вечер", "Вечер"])
        let said = model.message

        // The owner turns «Звук» on in the agent's menu: both wallpapers that show.
        agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try fixture.soundOn("100") == true && fixture.soundOn("300") == true && model.soundFollowed == 2)
        // Nothing goes back to the display a value was taken from for that value; what the other
        // display holds for it is the stale copy, and that one is brought up to date. Silently.
        #expect(agent.lines(named: "mute").isEmpty && model.message == said)
        #expect(agent.copyMuted(display: 1, key: "300") == false && agent.copyMuted(display: 2, key: "100") == false)

        // Each display moves on by one, to the wallpaper the other one showed.
        agent.moveOn(display: 1)
        agent.moveOn(display: 2)
        #expect(agent.shown(1)?.key == "300" && agent.shown(2)?.key == "100")
        #expect(agent.shown(1)?.muted == false && agent.shown(2)?.muted == false, "each display has the choice in its own copy")
        await model.poll(includeJob: false)
        await model.poll(includeJob: false)
        #expect(try fixture.soundOn("100") == true && fixture.soundOn("300") == true && model.soundFollowed == 2)

        // The next handover carries the choice to both displays.
        var options = PlaylistOptions()
        options.intervalSeconds = 600
        await model.execute(.setPlaylistOptions("Вечер", options))
        for display in [UInt32(1), 2] {
            #expect(agent.copyMuted(display: display, key: "100") == false && agent.copyMuted(display: display, key: "300") == false)
        }
        #expect(agent.lines(named: "mute").isEmpty)
    }

    // The variant with one step: a value taken from one display, then the other display comes to
    // that wallpaper from its own copy, and then shows it alone.
    @Test func aChoiceTakenFromOneDisplayIsNotDroppedWhenTheOtherShowsThatWallpaperAlone() async throws {
        let fixture = try await TwoDisplayFixture()
        defer { fixture.sandbox.remove() }
        let (model, agent) = (fixture.model, fixture.agent)
        // `mute` for display 1 only, past the application (driftglassctl does that).
        _ = try agent.send(.mute(display: 1, muted: false), timeout: 1)
        let before = agent.actions
        await model.poll(includeJob: false)
        #expect(try fixture.soundOn("100") == true && fixture.soundOn("300") == nil && model.soundFollowed == 1)
        // Display 2, which does not show 100, got the playlist again; display 1 got nothing.
        let sent = agent.actions.dropFirst(before.count).map { try? sentObject($0) }
        #expect(sent.count == 1 && sent.first??["request"] as? String == "set-playlist" && (sent.first??["display"] as? NSNumber)?.intValue == 2)

        agent.moveOn(display: 2)
        #expect(agent.shown(2)?.key == "100" && agent.shown(2)?.muted == false)
        await model.poll(includeJob: false)
        agent.moveOn(display: 1)
        await model.poll(includeJob: false)
        #expect(try fixture.soundOn("100") == true && model.soundFollowed == 1)
    }

    // Two displays that show the same wallpaper with different sound: neither is taken, and no
    // display is handed anything for it.
    @Test func twoDisplaysThatDisagreeAreLeftAsTheyAre() async throws {
        let fixture = try await TwoDisplayFixture()
        defer { fixture.sandbox.remove() }
        let (model, agent) = (fixture.model, fixture.agent)
        agent.moveOn(display: 2)
        _ = try agent.send(.mute(display: 1, muted: false), timeout: 1)
        #expect(agent.shown(1)?.key == "100" && agent.shown(2)?.key == "100" && agent.shown(2)?.muted == true)
        let before = agent.actions
        await model.poll(includeJob: false)
        #expect(try fixture.soundOn("100") == nil && model.soundFollowed == 0 && agent.actions == before)
    }

    // A display that refuses the playlist keeps its stale copy; that is said, once.
    @Test func aDisplayThatRefusesThePlaylistIsNamed() async throws {
        let fixture = try await TwoDisplayFixture()
        defer { fixture.sandbox.remove() }
        let (model, agent) = (fixture.model, fixture.agent)
        agent.refusedPlaylistOn = [2]
        _ = try agent.send(.mute(display: 1, muted: false), timeout: 1)
        await model.poll(includeJob: false)
        #expect(try fixture.soundOn("100") == true)
        #expect(model.message?.isError == true && model.message?.text.contains("Display 2") == true)
        let handovers = agent.lines(named: "set-playlist").count
        let said = model.message
        await model.poll(includeJob: false)
        #expect(agent.lines(named: "set-playlist").count == handovers && model.message == said)
    }
}

@Suite @MainActor struct ReviewFinishHandoverTests {
    /// The playlist «Вечер» (100, 300) plays on the display of the fake agent, 100 showing, muted.
    func playing() async throws -> ModelFixture {
        let fixture = try await fourFixture(capabilities: finishingRound)
        await fixture.model.execute(.createPlaylist("Вечер", adding: ["100", "300"]))
        await fixture.model.execute(.assignPlaylist("Вечер", display: 1))
        return fixture
    }

    func soundOn(_ fixture: ModelFixture, _ key: String) throws -> Bool? { try fixture.world.service.savedSettings(key: key).soundOn }

    /// What the agent's copy of the playlist holds for an item.
    func copyMuted(_ fixture: ModelFixture, _ key: String) -> Bool? {
        (fixture.agent.playlistObject?["items"] as? [[String: Any]])?.first { $0["key"] as? String == key }?["muted"] as? Bool
    }

    // Medium: a handover between the change in the menu and the next look carried the library's
    // old value into the agent's item copy, and the choice was lost one round later.
    @Test func aHandoverBeforeTheNextLookCarriesTheMenuChoice() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.menuSound(on: true)
        // No look in between: the playlist changes for another reason.
        await model.execute(.addToPlaylist("Вечер", keys: ["200"]))
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1)
        #expect(copyMuted(fixture, "100") == false, "the handover names the item with the sound of the menu")
        // One round later the wallpaper comes up with that sound, and the library keeps it.
        await model.execute(.playlistNext(display: 1))
        await model.execute(.playlistPrevious(display: 1))
        #expect(model.displays.first?.wallpaper?.playlistKey == "100" && fixture.agent.shownMuted == false)
        await model.poll(includeJob: false)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1 && fixture.agent.lines(named: "mute").isEmpty)
    }

    @Test func aSoundChoiceOfTheWindowForAnotherWallpaperCarriesTheMenuChoiceToo() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.menuSound(on: true)
        await model.execute(.setItemSound(itemID: "300", on: true))
        #expect(try soundOn(fixture, "100") == true && soundOn(fixture, "300") == true && model.soundFollowed == 1)
        #expect(copyMuted(fixture, "100") == false && copyMuted(fixture, "300") == false)
    }

    @Test func assigningThePlaylistAgainCarriesTheMenuChoice() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        fixture.agent.menuSound(on: true)
        await model.execute(.assignPlaylist("Вечер", display: 1))
        #expect(try soundOn(fixture, "100") == true && copyMuted(fixture, "100") == false && fixture.agent.shownMuted == false)
    }

    // Medium: the regular look could swallow the handover of a renamed playlist.
    @Test func aLookDuringARenameDoesNotSwallowTheHandover() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        var names = ["Вечер", "Утро"]
        for round in 0..<20 {
            let (old, new) = (names[0], names[1])
            let looking = Task { @MainActor in
                while !Task.isCancelled { await model.poll(includeJob: false) }
            }
            await model.execute(.renamePlaylist(old, to: new))
            looking.cancel()
            await looking.value
            await model.poll(includeJob: false)
            #expect(model.displays.first?.playlist?.name == new, "round \(round): the display plays under \(model.displays.first?.playlist?.name ?? "nothing")")
            #expect(model.playlistsToResend.isEmpty && model.renamedPlaylists.isEmpty)
            names.swapAt(0, 1)
        }
    }

    // The other half of that fix: a rename whose reading of the library was overtaken by a newer
    // one stays due until `playlists` knows the new name, and is dropped when it never will.
    @Test func aRenameStaysDueWhileTheLibraryIsBeingReadAgain() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // The rename is in the library; the model still holds the reading of before, and a newer
        // reading is under way.
        try fixture.world.service.renamePlaylist("Вечер", to: "Утро")
        model.reloadGeneration += 1
        model.renamedPlaylists[PlaylistInfo.nameKey("Вечер")] = "Утро"
        model.playlistsToResend.insert("Утро")
        let handovers = fixture.agent.lines(named: "set-playlist").count
        await model.poll(includeJob: false)
        #expect(model.displays.first?.playlist?.name == "Вечер" && fixture.agent.lines(named: "set-playlist").count == handovers)
        #expect(model.renamedPlaylists == [PlaylistInfo.nameKey("Вечер"): "Утро"] && model.playlistsToResend == ["Утро"])
        // The reading arrives: the next look hands the playlist over under its new name.
        await model.reloadLibrary(report: false)
        #expect(model.playlistsReading == model.reloadGeneration && model.playlist(named: "Утро") != nil)
        await model.poll(includeJob: false)
        #expect(model.displays.first?.playlist?.name == "Утро" && model.renamedPlaylists.isEmpty && model.playlistsToResend.isEmpty)

        // A new name the library does not hold although it was read: nothing to wait for.
        model.renamedPlaylists[PlaylistInfo.nameKey("Утро")] = "Нет такого"
        model.playlistsToResend.insert("Нет такого")
        await model.poll(includeJob: false)
        #expect(model.displays.first?.playlist?.name == "Утро" && model.renamedPlaylists.isEmpty && model.playlistsToResend.isEmpty)
    }

    // The looks at the agent overlap now and then (the regular one, the one before a handover):
    // a status that was asked for before one the library already followed must not be followed
    // after it, or the sound of before comes back for two seconds, or for good.
    @Test func aStatusAskedForBeforeOneAlreadyFollowedIsNotFollowedAfterIt() async throws {
        let fixture = try await playing()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        // A status is asked for and answered (100, muted); its reply is still on its way.
        fixture.agent.holdNextStatus()
        let late = Task { await model.poll(includeJob: false) }
        for _ in 0..<400 where !fixture.agent.statusIsHeld { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(fixture.agent.statusIsHeld)
        // The owner turns the sound on in the agent's menu, and the next look follows that.
        fixture.agent.menuSound(on: true)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1)
        // The old status arrives: it says "muted", and it is too old to say anything.
        fixture.agent.releaseHeldStatus()
        await late.value
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1)
        await model.poll(includeJob: false)
        #expect(try soundOn(fixture, "100") == true && model.soundFollowed == 1 && fixture.agent.shownMuted == false)
    }

    // Low: a rule the agent reports although it does not list the rule's capability.
    @Test func aReportedRuleWithoutItsCapabilityIsShownOff() async throws {
        let fixture = try await fourFixture()
        defer { fixture.sandbox.remove() }
        let model = fixture.model
        let line = #"{"ok":true,"state":{"version":2,"pid":7,"capabilities":["rules"],"rules":{"onBattery":"keep","lowPowerMode":"keep","fps":30,"sceneScale":1,"pauseWhenCovered":true,"clicks":true},"displays":[]}}"#
        let state = try #require(try AgentReply.parse(line: line).state)
        #expect(state.rules?.clicks == true && !state.can("clicks"))
        model.agent = .running(state)
        let view = model.rulesView
        // Blocked, with the reason, and without a value: the switch keeps its off default.
        #expect(view.blocked == [.clicks: Text.clicksNotInAgent, .audio: Text.audioNotInAgent] && view.rules.clicks == nil && view.rules[.clicks] == nil)
        #expect(view.reason(for: .clicks) == Text.clicksNotInAgent && view.rules.fps == 30 && view.reason(for: .fps) == nil)
    }
}
