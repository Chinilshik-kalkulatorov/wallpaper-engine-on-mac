import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import AgentCore

/// Round 3 of 1.0.0 through the agent and its socket (docs/02-architecture.md, "Increment 11
/// contract", round 3): application rules, hot keys, profiles, the picture kind, a fade asked for
/// by `set`, the screensaver's source per display, files and folders chosen for a web wallpaper,
/// and the reset of a page's web storage.
///
/// Every agent is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`, a throw-away run-time
/// directory): nothing of it can be seen or heard. The applications the rules look at come from
/// the test hook `apps`, never from the owner's; a test agent registers no hot key with the system
/// (its stand-in is pressed by the hook `hotkey`), and no key event is posted.
@Suite("Round 3 through the agent", .serialized, .showsWindows)
struct RoundThreeEndToEndTests {
    func sceneAgent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                           "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual", "DRIFTGLASS_TEST_POWER": "ac"]
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    func playing(_ agent: TestAgent, _ path: URL, timeout: TimeInterval = 20) async throws -> TestAgent.Answer {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) {
            $0.wallpaper?.source == path.path && $0.display?.playing == true
        }
        let why = "\(path.lastPathComponent) does not play: \(String(describing: answer.wallpaper?.source)) "
            + "\(String(describing: answer.display?.pauseReasons)) \(answer.display?.error ?? "")"
        #expect(met, "\(why)")
        return answer
    }

    func saved(_ agent: TestAgent) throws -> PersistedState {
        try PersistedState.load(from: agent.runtime.appendingPathComponent("agent-state.json"))
    }

    // MARK: Application rules

    @Test func applicationRulesOverrideTheListsAndALoadingRuleGivesBackWhatShowed() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        let third = try TestWallpapers.patternScene(in: agent.runtime, name: "third")
        #expect(try await agent.status().reply.state.capabilities?.contains("app-rules") == true)
        #expect(try await agent.request(["set", first.path]).reply.ok)
        _ = try await playing(agent, first)

        // «Пауза» while an application runs.
        var reply = try agent.send(["request": "set-app-rules", "rules": [["app": "com.example.game", "name": "Game", "condition": "running", "action": "pause"]]])
        #expect(reply.ok && reply.state.appRules?.count == 1 && reply.state.activeAppRule == nil, "\(reply.error ?? "")")
        try agent.hook("apps", ["running": "com.example.game,com.example.other"])
        var (met, answer) = try await agent.waitForStatus { $0.display?.pauseReasons.contains("app-rule") == true }
        #expect(met, "\(String(describing: answer.display?.pauseReasons))")
        #expect(answer.reply.state.activeAppRule?.app == "com.example.game" && answer.reply.state.activeAppRule?.action == "pause")
        #expect(answer.display?.playback?.conditions.focused == false)
        try agent.hook("apps", ["running": "com.example.other"])
        answer = try await playing(agent, first)
        #expect(answer.reply.state.activeAppRule == nil)

        // «Продолжать работу» while the application covers the wallpaper: the list whenCovered
        // (pause; since 1.1.0 not the default) says nothing meanwhile.
        #expect(try await agent.request(["set-rules", "whenCovered=pause"]).reply.ok)
        reply = try agent.send(["request": "set-app-rules", "rules": [["app": "com.example.editor", "condition": "covered", "action": "run"]]])
        #expect(reply.ok)
        try agent.hook("occlusion", ["covered": true])
        (met, answer) = try await agent.waitForStatus { $0.display?.pauseReasons == ["occluded"] }
        #expect(met, "covered, the list holds it: \(String(describing: answer.display?.pauseReasons))")
        try agent.hook("apps", ["covered": "com.example.editor"])
        answer = try await playing(agent, first)
        #expect(answer.reply.state.activeAppRule?.condition == "covered" && answer.display?.covered == true)
        try agent.hook("apps", ["covered": ""])
        (met, answer) = try await agent.waitForStatus { $0.display?.pauseReasons == ["occluded"] }
        #expect(met)
        try agent.hook("occlusion", ["covered": false])
        _ = try await playing(agent, first)

        // «Загрузить обои»: shown while the rule holds, and what showed before comes back.
        reply = try agent.send(["request": "set-app-rules", "rules": [["app": "com.example.game", "condition": "running", "action": "loadwallpaper",
                                                                       "target": ["path": second.path]]]])
        #expect(reply.ok)
        try agent.hook("apps", ["running": "com.example.game"])
        answer = try await playing(agent, second)
        (met, answer) = try await agent.waitForStatus { $0.reply.state.activeAppRule?.loaded == true }
        #expect(met && answer.reply.state.activeAppRule?.restoresAtEnd == true)
        #expect(try saved(agent).appRuleHold?.saved.all?.path == first.path, "what showed before is kept on disk")
        // Review of round 3: requests of the owner that fail change nothing, so they are no choice
        // of his: what showed before still comes back.
        let missing = try await agent.request(["set", agent.runtime.appendingPathComponent("none.png").path])
        #expect(!missing.reply.ok && missing.reply.code == "not-found", "\(missing.reply.code ?? "")")
        let noProfile = try agent.send(["request": "profile", "action": "load", "name": "Nope"])
        #expect(!noProfile.ok && noProfile.code == "no-profile")
        let noDisplay = try agent.send(["request": "stop", "display": 987_654])
        #expect(!noDisplay.ok)
        #expect(try await agent.status().reply.state.activeAppRule?.restoresAtEnd == true)
        #expect(try saved(agent).appRuleHold?.restores == true)
        try agent.hook("apps", ["running": ""])
        _ = try await playing(agent, first)
        #expect(!agent.log.contains("the owner chose what shows while the loading rule held; it stays"))
        #expect(try saved(agent).appRuleHold == nil && saved(agent).all?.path == first.path)

        // The owner chooses something while it holds: his choice stays when it ends.
        try agent.hook("apps", ["running": "com.example.game"])
        _ = try await playing(agent, second)
        #expect(try await agent.request(["set", third.path]).reply.ok)
        #expect(try await agent.status().reply.state.activeAppRule?.restoresAtEnd == false)
        try agent.hook("apps", ["running": ""])
        try await Task.sleep(nanoseconds: 600_000_000)
        answer = try await playing(agent, third)
        #expect(agent.log.contains("the owner chose what shows while the loading rule held; it stays"))

        // The rules are saved; an empty list removes them.
        #expect(try saved(agent).appRules?.count == 1)
        reply = try agent.send(["request": "set-app-rules", "rules": [Any]()])
        let rulesOnDisk = try saved(agent).appRules
        #expect(reply.ok && reply.state.appRules == [] && rulesOnDisk == nil)
        await agent.quit()
    }

    /// An agent that ends while a loading rule holds: at the next start the rule holds no more
    /// (a new agent knows no application of the test), and what showed before it comes back
    /// before anything is shown.
    @Test func aLoadingRuleThatHeldWhenTheAgentEndedGivesBackAtTheNextStart() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        #expect(try await agent.request(["set", first.path]).reply.ok)
        _ = try await playing(agent, first)
        #expect(try agent.send(["request": "set-app-rules", "rules": [["app": "com.example.game", "condition": "running",
                                                                      "action": "loadwallpaper", "target": second.path]]]).ok)
        try agent.hook("apps", ["running": "com.example.game"])
        _ = try await playing(agent, second)
        #expect(try saved(agent).all?.path == second.path && saved(agent).appRuleHold != nil)
        await agent.quit()

        try await agent.start()
        let answer = try await playing(agent, first)
        #expect(answer.reply.state.activeAppRule == nil && answer.reply.state.appRules?.count == 1)
        #expect(try saved(agent).appRuleHold == nil && saved(agent).all?.path == first.path)
        #expect(agent.log.contains("what showed before the loading rule comes back at this start"))
        // The rule holds again: the target loads behind what the start showed.
        try agent.hook("apps", ["running": "com.example.game"])
        _ = try await playing(agent, second)
        await agent.quit()
    }

    // MARK: Hot keys

    @Test func hotKeysGoThroughTheStandInAndDoWhatTheySay() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        #expect(try await agent.request(["set", first.path]).reply.ok)
        _ = try await playing(agent, first)
        let keys: [[String: Any]] = [["action": "pause", "keyCode": 35, "modifiers": ["control", "option", "command"]],
                                     ["action": "wallpaper", "keyCode": 18, "modifiers": ["control", "shift"], "value": second.path, "title": "Second"],
                                     ["action": "windowsettings", "keyCode": 1, "modifiers": ["command", "shift"]],
                                     ["action": "mute", "keyCode": 46, "modifiers": ["option"]],
                                     ["action": "playlist", "keyCode": 19, "modifiers": ["control", "option"], "value": "Nope"]]
        let reply = try agent.send(["request": "set-hotkeys", "hotkeys": keys])
        #expect(reply.ok, "\(reply.error ?? "")")
        let state = try #require(reply.state.hotkeys)
        #expect(reply.state.hotkeyRegistrar == "test", "a test agent registers nothing with the system")
        #expect(state.map(\.registered) == [true, true, true, false, true] && state[3].error?.contains("Option") == true)
        #expect(state[0].keys == "⌃⌥⌘P" && state[1].title == "Second")
        #expect(agent.log.contains("hot keys: this agent registers none with the system"))

        // «Приостановить обои», twice.
        try agent.hook("hotkey", ["index": 0])
        var (met, answer) = try await agent.waitForStatus { $0.display?.pauseReasons == ["user"] }
        #expect(met)
        try agent.hook("hotkey", ["keyCode": 35, "modifiers": "command,option,control"])
        _ = try await playing(agent, first)
        // A wallpaper of its own.
        try agent.hook("hotkey", ["index": 1])
        answer = try await playing(agent, second)
        #expect(answer.reply.state.hotkeys?[1].presses == 1)
        // A window action: this agent runs from no application bundle, so there is nothing to open.
        let window = try agent.send(["request": "test-hook", "hook": "hotkey", "index": 2])
        #expect(!window.ok && window.code == "not-found")
        // A combination that is not registered is not pressed.
        let refused = try agent.send(["request": "test-hook", "hook": "hotkey", "index": 3])
        #expect(!refused.ok)
        // Review of round 3: a saved playlist nobody knows is not found (not «no profile»).
        let noPlaylist = try agent.send(["request": "test-hook", "hook": "hotkey", "index": 4])
        #expect(!noPlaylist.ok && noPlaylist.code == "not-found", "\(noPlaylist.code ?? "")")

        // Saved, and registered again after a restart.
        await agent.quit()
        try await agent.start(["--no-restore"])
        (met, answer) = try await agent.waitForStatus { $0.reply.state.hotkeys?.count == 5 }
        #expect(met && answer.reply.state.hotkeys?.map(\.registered) == [true, true, true, false, true])
        await agent.quit()
    }

    // MARK: Profiles

    @Test func profilesAreSavedLoadedListedAndDeleted() async throws {
        let agent = try sceneAgent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        #expect(try await agent.request(["set", first.path, "--property", "topleft=0 1 0"]).reply.ok)
        _ = try await playing(agent, first)

        let save = try agent.send(["request": "profile", "action": "save", "name": "Один"])
        #expect(save.ok, "\(save.error ?? "")")
        let profile = try #require(save.profile)
        #expect(profile.layout == .separate && profile.shownEntries == 2, "the display's own entry and the main display's for every display")
        guard case .wallpaper(let item)? = profile.all else { Issue.record("no wallpaper"); return }
        #expect(item.path == first.path && item.properties["topleft"] == .string("0 1 0"))
        #expect(save.state.profiles?.map(\.name) == ["Один"] && save.state.profiles?.first?.origin == "agent")

        #expect(try await agent.request(["set", second.path]).reply.ok)
        _ = try await playing(agent, second)
        let load = try agent.send(["request": "profile", "action": "load", "name": "Один"])
        #expect(load.ok, "\(load.error ?? "")")
        var answer = try await playing(agent, first)
        #expect(answer.wallpaper?.properties?.first { $0.name == "topleft" }?.value == .string("0 1 0"))
        #expect(try saved(agent).all?.path == first.path, "a profile becomes the saved state")

        // A profile of the window's list (the catalogue file) comes first and is in the tray.
        let catalogue = agent.runtime.appendingPathComponent("agent-catalog.json")
        let object: [String: Any] = ["profiles": [["name": "Два", "profile": ["layout": "separate", "all": ["wallpaper": ["path": second.path]]]]]]
        try JSONSerialization.data(withJSONObject: object).write(to: catalogue)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: catalogue.path)
        answer = try await agent.status()
        #expect(answer.reply.state.profiles?.map(\.name) == ["Два", "Один"] && answer.reply.state.profiles?.first?.origin == "catalogue")
        #expect(answer.reply.state.catalogue?.profiles == 1)
        let menu = try #require(try agent.hook("menu-items")["menu"] as? [[String: Any]])
        let submenu = try #require(menu.first { $0["title"] as? String == MenuText.savedProfiles })
        #expect((submenu["children"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["Два", "Один"])
        try agent.hook("menu-item-click", ["action": "saved-profile:0"])
        _ = try await playing(agent, second)

        // A profile the request carries; a name nobody knows.
        let inline = try agent.send(["request": "profile", "action": "load", "profile": ["layout": "separate", "all": ["wallpaper": first.path]]])
        #expect(inline.ok)
        _ = try await playing(agent, first)
        let unknown = try agent.send(["request": "profile", "action": "load", "name": "Три"])
        #expect(!unknown.ok && unknown.code == "no-profile")
        // «Пусто» in the profile: the display shows nothing.
        let empty = try agent.send(["request": "profile", "action": "load", "profile": ["layout": "separate", "all": ["none": true]]])
        #expect(empty.ok)
        let (met, nothing) = try await agent.waitForStatus { $0.wallpaper == nil }
        #expect(met && nothing.display?.windowVisible == false)

        let delete = try agent.send(["request": "profile", "action": "delete", "name": "Один"])
        #expect(delete.ok && delete.state.profiles?.map(\.name) == ["Два"])
        #expect(try saved(agent).profiles == nil)
        await agent.quit()
    }

    // MARK: Pictures

    static func writePicture(_ url: URL, frames colours: [(CGFloat, CGFloat, CGFloat)], width: Int = 64, height: Int = 32, type: String) throws {
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, colours.count, nil))
        for colour in colours {
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: colour.0, green: colour.1, blue: colour.2, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let image = try #require(context.makeImage())
            let properties: [CFString: Any] = type == "com.compuserve.gif" ? [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] : [:]
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test func aPictureIsAWallpaperWithTheScalingOfAVideo() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac"])
        try await agent.start(["--no-restore"])
        let still = agent.runtime.appendingPathComponent("still.png")
        try Self.writePicture(still, frames: [(1, 0, 0)], type: "public.png")
        let set = try await agent.request(["set", still.path, "--option", "scaling=fit"])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        var answer = try await playing(agent, still)
        #expect(answer.wallpaper?.kind == "image" && answer.wallpaper?.title == "still")
        let image = try #require(answer.wallpaper?.renderer?.image)
        #expect(image.originalWidth == 64 && image.originalHeight == 32 && image.frames == 1 && !image.animated)
        let display = try #require(answer.display)
        // fit: the whole picture, as wide as the display, centred.
        #expect(abs(image.pictureWidth - Double(display.pointWidth)) < 1 && abs(image.pictureHeight - Double(display.pointWidth) / 2) < 1, "\(image)")
        #expect(answer.wallpaper?.optionSupport?.scaling == .live && answer.wallpaper?.optionSupport?.rate == OptionReach.none)
        #expect(try await agent.request(["set-options", "scaling=stretch"]).reply.ok)
        answer = try await agent.status()
        #expect(abs((answer.wallpaper?.renderer?.image?.pictureHeight ?? 0) - Double(display.pointHeight)) < 1)
        #expect(try await agent.request(["pause"]).reply.ok)
        #expect(try await agent.status().display?.playing == false)
        #expect(try await agent.request(["resume"]).reply.ok)
        // A picture has no properties.
        let refused = try await agent.request(["set", still.path, "--property", "speed=1"])
        #expect(!refused.reply.ok && refused.reply.code == "invalid-property")

        // A gif plays its frames.
        let moving = agent.runtime.appendingPathComponent("moving.gif")
        try Self.writePicture(moving, frames: [(1, 0, 0), (0, 1, 0), (0, 0, 1)], type: "com.compuserve.gif")
        #expect(try await agent.request(["set", moving.path]).reply.ok)
        answer = try await playing(agent, moving)
        let gif = try #require(answer.wallpaper?.renderer?.image)
        #expect(gif.frames == 3 && gif.animated && answer.wallpaper?.optionSupport?.rate == .live)
        #expect(try saved(agent).all?.path == moving.path, "saved like any wallpaper")
        // A look at the window, when this Mac lets the test runner capture one and a display is
        // awake (ScreenCaptureKit lists no display while the screen is locked or asleep).
        if WindowCapture.permitted, let number = answer.display?.windowNumber {
            do {
                let pixels = try await WindowCapture.pixels(windowID: UInt32(number), width: 64, height: 40)
                print("MEASURE a gif as wallpaper: the middle pixel \(pixels.pixel(32, 20))")
            } catch {
                print("MEASURE a gif as wallpaper: no capture (\(error))")
            }
        }
        await agent.quit()
    }

    // MARK: A fade from the window, and the screensaver per display

    @Test func aSetFadesWhenAskedAndTheScreensaverTakesASourcePerDisplay() async throws {
        let agent = try sceneAgent(["DRIFTGLASS_TEST_SPLIT_DISPLAY": "2", "DRIFTGLASS_TEST_IDLE": "0", "DRIFTGLASS_TEST_MEDIA": "none"])
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        let status = try await agent.status()
        let displays = status.reply.state.displays
        #expect(displays.count == 2)
        let left = try #require(displays.first), right = try #require(displays.last)
        #expect(try await agent.request(["set", first.path, "--display", String(left.id)]).reply.ok)
        _ = try await playing(agent, first)

        // «Выцветание» of a change made in the window.
        let fade = try agent.send(["request": "set", "path": second.path, "display": Int(left.id), "transition": "fade", "transitionSeconds": 0.5])
        #expect(fade.ok, "\(fade.error ?? "")")
        #expect(agent.log.contains("for a fade") && agent.log.contains("over 0.5 s"), "the log names the fade")
        let shown = try #require(fade.state.displays.first { $0.id == left.id }?.wallpaper)
        #expect(shown.source == second.path)
        // A set without a transition loads as before.
        #expect(try await agent.request(["set", first.path, "--display", String(right.id)]).reply.ok)

        // The left display shows its own wallpaper as screensaver, the right one an item of its own.
        let uuid = try #require(right.uuid)
        let settings = try agent.send(["request": "set-screensaver", "screensaver": ["source": "current", "displays": [uuid: ["path": second.path]]]])
        #expect(settings.ok && settings.state.screensaver?.displays?[uuid] == .item(PlaylistItem(key: ScreensaverSource.itemKey, path: second.path)))
        let start = try agent.send(["request": "screensaver", "action": "start"])
        #expect(start.ok, "\(start.error ?? "")")
        let (met, answer) = try await agent.waitForStatus { $0.reply.state.screensaver?.active == true && $0.reply.state.screensaver?.starting == false }
        let saver = try #require(answer.reply.state.screensaver)
        #expect(met && saver.shows == "mixed", "\(saver)")
        #expect(Set(saver.windows?.map(\.display) ?? []) == [left.id, right.id])
        #expect(answer.reply.state.displays.first { $0.id == right.id }?.pauseReasons.contains("screensaver") == true, "the right one's own is held")
        #expect(answer.reply.state.displays.first { $0.id == left.id }?.pauseReasons.contains("screensaver") == false, "the left one's own plays")
        #expect(try agent.send(["request": "screensaver", "action": "stop"]).ok)
        let (ended, after) = try await agent.waitForStatus { $0.reply.state.screensaver?.active == false && !$0.reply.state.displays.contains { $0.pauseReasons.contains("screensaver") } }
        #expect(ended, "\(after.reply.state.displays.map(\.pauseReasons))")
        // Back to the common source for that display.
        let common = try agent.send(["request": "set-screensaver", "screensaver": ["displays": [uuid: NSNull()]]])
        #expect(common.ok && common.state.screensaver?.displays == nil)

        // Review of round 3: a hot key keeps its display by UUID (ids change between starts),
        // and a press finds the display by it.
        let third = try TestWallpapers.patternScene(in: agent.runtime, name: "third")
        let keys = try agent.send(["request": "set-hotkeys", "hotkeys": [["action": "wallpaper", "keyCode": 18, "modifiers": ["control"],
                                                                           "value": third.path, "display": Int(right.id)]]])
        #expect(keys.ok && keys.state.hotkeys?.first?.displayUUID == uuid && keys.state.hotkeys?.first?.display == right.id, "\(keys.error ?? "")")
        #expect(try saved(agent).hotkeys?.first?.displayUUID == uuid && saved(agent).hotkeys?.first?.display == nil)
        try agent.hook("hotkey", ["index": 0])
        var (shows, now) = try await agent.waitForStatus { $0.reply.state.displays.first { $0.id == right.id }?.wallpaper?.source == third.path }
        #expect(shows && now.reply.state.displays.first { $0.id == left.id }?.wallpaper?.source == second.path)

        // Review of round 3: a loading rule of one display that begins to hold on another loads
        // its target there too, and gives both back when it ends.
        let fourth = try TestWallpapers.patternScene(in: agent.runtime, name: "fourth")
        #expect(try agent.send(["request": "set-app-rules", "rules": [["app": "com.example.game", "condition": "focused", "action": "loadwallpaper",
                                                                      "target": fourth.path]]]).ok)
        try agent.hook("apps", ["focused": "com.example.game", "display": Int(left.id)])
        (shows, now) = try await agent.waitForStatus { $0.reply.state.displays.first { $0.id == left.id }?.wallpaper?.source == fourth.path }
        #expect(shows && now.reply.state.displays.first { $0.id == right.id }?.wallpaper?.source == third.path)
        try agent.hook("apps", ["focused": "com.example.game", "display": Int(right.id)])
        (shows, now) = try await agent.waitForStatus { $0.reply.state.displays.first { $0.id == right.id }?.wallpaper?.source == fourth.path }
        #expect(shows && now.reply.state.activeAppRule?.holdsOn.sorted() == [left.id, right.id].sorted(), "\(String(describing: now.reply.state.activeAppRule))")
        #expect(agent.log.contains("its target is loaded there"))
        try agent.hook("apps", ["focused": ""])
        (shows, now) = try await agent.waitForStatus {
            $0.reply.state.displays.first { $0.id == left.id }?.wallpaper?.source == second.path
                && $0.reply.state.displays.first { $0.id == right.id }?.wallpaper?.source == third.path
        }
        #expect(shows && now.reply.state.activeAppRule == nil, "\(now.reply.state.displays.map { $0.wallpaper?.source ?? "-" })")
        await agent.quit()
    }

    // MARK: Files and folders chosen for a web wallpaper, and its storage

    func webItem(in folder: URL) throws -> URL {
        let item = folder.appendingPathComponent("web-chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data(#"""
        {"type":"web","file":"index.html","title":"Chosen files","general":{"properties":{
          "pic":{"order":1,"text":"Picture","type":"file","value":""},
          "album":{"order":2,"text":"Album","type":"directory","mode":"fetchall"}}}}
        """#.utf8).write(to: item.appendingPathComponent("project.json"))
        try Data(#"""
        <!doctype html><html><body style="margin:0;background:#123"><script>
        var n = +(localStorage.getItem('n') || 0);
        localStorage.setItem('n', String(n + 1));
        fetch('probe-' + n + '.txt').catch(function () {});
        window.wallpaperPropertyListener = {
          applyUserProperties: function (p) {
            if (p.pic && p.pic.value) {
              var image = new Image(); image.src = 'file:///' + p.pic.value; window.kept = image;
              var sibling = p.pic.value.replace(/[^\/]*$/, 'other.png');
              fetch(sibling).catch(function () {});
            }
          },
          userDirectoryFilesAddedOrChanged: function (name, files) {
            files.forEach(function (file) { var one = new Image(); one.src = 'file:///' + file; (window.shots = window.shots || []).push(one); });
          }
        };
        </script></body></html>
        """#.utf8).write(to: item.appendingPathComponent("index.html"))
        try Data("zero".utf8).write(to: item.appendingPathComponent("probe-0.txt"))
        return item
    }

    @Test func aWebPageGetsTheFilesChosenForItAndNothingElseAndItsStorageCanBeEmptied() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac"])
        try await agent.start(["--no-restore"])
        let item = try webItem(in: agent.runtime)
        let mine = agent.runtime.appendingPathComponent("mine", isDirectory: true)
        try FileManager.default.createDirectory(at: mine.appendingPathComponent("album"), withIntermediateDirectories: true)
        for name in ["sea picture.png", "other.png", "album/one.png", "album/two.png"] {
            try Data("x".utf8).write(to: mine.appendingPathComponent(name))
        }
        let picture = mine.appendingPathComponent("sea picture.png").path
        let album = mine.appendingPathComponent("album").path

        let set = try agent.send(["request": "set", "path": item.path, "properties": ["pic": picture, "album": album]])
        #expect(set.ok, "\(set.error ?? "")")
        var (met, answer) = try await agent.waitForStatus(timeout: 20) { ($0.wallpaper?.renderer?.web?.files?.fromUser ?? 0) >= 3 }
        var files = try #require(answer.wallpaper?.renderer?.web?.files)
        #expect(met && files.fromUser == 3 && files.userFiles == 1 && files.userFolders == 1 && files.directoryFiles == 2, "\(files)")
        try await Task.sleep(nanoseconds: 500_000_000)
        files = try #require(try await agent.status().wallpaper?.renderer?.web?.files)
        #expect(files.unanswered >= 1 && files.fromUser == 3, "the sibling that was not chosen is not served: \(files)")
        let state = try #require(answer.wallpaper?.properties?.first { $0.name == "pic" })
        #expect(state.value == .string(picture) && state.settable)
        #expect(agent.log.contains("the folder property album (a folder chosen for it): 2 file(s) handed to the page"))

        // Another file: the page is loaded again with it.
        let other = mine.appendingPathComponent("other.png").path
        let change = try agent.send(["request": "set-properties", "properties": ["pic": other]])
        #expect(change.ok, "\(change.error ?? "")")
        #expect(change.state.displays.first?.wallpaper?.renderer?.notes.contains("the page was loaded again for the file or folder chosen for it") == true)
        let missing = try agent.send(["request": "set-properties", "properties": ["pic": mine.appendingPathComponent("none.png").path]])
        #expect(!missing.ok && missing.code == "invalid-property")

        // Web storage: each load counts up; «Сбросить» empties it.
        func probes() async throws -> (answered: Int, unanswered: Int) {
            try await Task.sleep(nanoseconds: 700_000_000)
            let files = try #require(try await agent.status().wallpaper?.renderer?.web?.files)
            return (files.answered, files.unanswered)
        }
        #expect(try agent.send(["request": "set", "path": item.path]).ok)
        let counted = try await probes()
        #expect(counted.unanswered >= 1, "the page has counted earlier loads and asks for a probe that is not there: \(counted)")
        let reset = try agent.send(["request": "reset-web-storage", "path": item.path])
        #expect(reset.ok, "\(reset.error ?? "")")
        #expect(reset.state.displays.first?.wallpaper?.renderer?.notes.contains("the page's web storage was emptied before it was loaded") == true)
        var fresh = try await probes()
        #expect(fresh.unanswered == 0, "after the reset the page starts from 0 again: \(fresh)")
        #expect(try agent.send(["request": "set", "path": item.path]).ok)
        #expect(try await probes().unanswered >= 1)
        // The same with `set` and `resetStorage`.
        #expect(try agent.send(["request": "set", "path": item.path, "resetStorage": true]).ok)
        fresh = try await probes()
        #expect(fresh.unanswered == 0, "\(fresh)")
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.kind == "web" }
        let notSaved = try saved(agent)
        #expect(met && notSaved.all?.path == item.path)
        // A wallpaper that is no web page has no web storage.
        let scene = try TestWallpapers.patternScene(in: agent.runtime)
        let refused = try agent.send(["request": "reset-web-storage", "path": scene.path])
        #expect(!refused.ok && refused.code == "unsupported-kind")
        await agent.quit()
        _ = await TestAgent.run(TestBinaries.agent, ["--remove-web-data"], environment: agent.environment)
    }
}
