import Foundation
import Testing
@testable import AgentCore

/// What the review of round 2 of 1.0.0 found, through the agent and its socket
/// (docs/02-architecture.md, "Increment 11 contract", round 2, capability `playback-rules`):
///
/// - a mute by rule (or `audioOutput` off) that arrived while a wallpaper was loading was lost,
///   and so was its end; the renderer of a fade was never told;
/// - a mute by rule loaded a web wallpaper again, and once more when it ended;
/// - `audioOutput` off did not silence the screensaver's own wallpaper;
/// - the option `audio` switched off left a page with the last spectrum instead of silence.
///
/// Every agent is a test agent (`DRIFTGLASS_TEST_HIDDEN_WINDOW=1`, a throw-away run-time
/// directory): nothing of it can be seen or heard. The scenes are the test host's pattern,
/// which plays nothing and draws a yellow square in its middle while its sound is on; the pages
/// have no sound source that plays. What the rules look at comes from the test hooks.
@Suite("Round 2 review through the agent", .serialized, .showsWindows)
struct RoundTwoReviewEndToEndTests {
    func agent(_ extra: [String: String] = [:]) throws -> TestAgent {
        let environment = ["DRIFTGLASS_SCENEHOST_MIRAGE": TestBinaries.testHost.path, "DRIFTGLASS_SCENE_ENGINE": "mirage",
                           "DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_CLOCK": "manual", "DRIFTGLASS_TEST_POWER": "ac"]
        let agent = try TestAgent(environment: environment.merging(extra) { $1 })
        agent.setEnvironment("DRIFTGLASS_ASSETS", try agent.makeAssets().path)
        return agent
    }

    func rules(_ agent: TestAgent, _ rules: [String: Any]) throws {
        let reply = try agent.send(["request": "set-rules", "rules": rules])
        #expect(reply.ok, "set-rules \(rules): \(reply.error ?? "")")
    }

    func occurrences(of text: String, in log: String) -> Int {
        log.components(separatedBy: text).count - 1
    }

    /// Waits until the agent's log has `text` at least `count` times.
    // (No `async let` in this file: one declared late in a long test function ended the test
    // process at the function's end with the Swift runtime's "freed pointer was not the last
    // allocation". A `Task` whose value is awaited does the same without it.)

    func waitForLog(_ agent: TestAgent, _ text: String, count: Int = 1, timeout: TimeInterval = 20) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if occurrences(of: text, in: agent.log) >= count { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return occurrences(of: text, in: agent.log) >= count
    }

    func playing(_ agent: TestAgent, _ path: String, timeout: TimeInterval = 30) async throws -> TestAgent.Answer {
        let (met, answer) = try await agent.waitForStatus(timeout: timeout) {
            $0.display?.playing == true && $0.wallpaper?.source == path && ($0.scene == nil || $0.scene?.host == "running")
        }
        #expect(met, "\(path) does not play: \(String(describing: answer.display?.pauseReasons)) \(String(describing: answer.wallpaper?.source))")
        return answer
    }

    // The test host draws a yellow square of 16 pixels in the middle of its picture while its
    // sound is on; without it the four quarters meet there.
    func yellowish(_ colour: RGB) -> Bool { colour.red > 180 && colour.green > 180 && colour.blue < 110 }

    /// Whether the middle of a window of the agent shows the sound square, when pictures can
    /// be taken; nil when they cannot. Waits until it is `wanted` (a frame takes a moment).
    func soundSquare(_ agent: TestAgent, window: Int? = nil, wanted: Bool, _ name: String) async throws -> Bool? {
        guard WindowCapture.permitted else { return nil }
        let number: Int
        if let window { number = window } else { number = try #require(try await agent.status().display?.windowNumber) }
        let pixels = try await pictureUntil(timeout: 8, {
            let image = try await WindowCapture.image(windowID: UInt32(number), width: 1280, height: 832)
            WindowCapture.keep(image, as: name)
            return try #require(ImagePixels(image))
        }, { self.yellowish($0.mean(0.5, 0.5, radius: 1)) == wanted })
        let middle = pixels.mean(0.5, 0.5, radius: 1)
        print("MEASURE sound square \(name): the middle is \(middle) (wanted \(wanted ? "the square" : "no square"))")
        return yellowish(middle)
    }

    // MARK: A rule that changes while a wallpaper loads

    @Test func aRuleThatSilencesWhileASceneLoadsReachesItsRendererAndSoDoesItsEnd() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_SCENEHOST_ARGS": "--fault slow-load=2500"])
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        if !WindowCapture.permitted { print("NOTE no Screen Recording permission: the sound square of the test host is not looked at") }
        let caughtUp = "what silences the wallpaper changed while it was loading"

        // «Вывод звука» goes off while the scene is loading: its renderer was made with the sound on.
        let loading = Task { try await agent.request(["set", first.path, "--sound"]) }
        #expect(await waitForLog(agent, "loading scene \"Test pattern\" with its sound on"), "\(agent.log.suffix(600))")
        try rules(agent, ["audioOutput": false])
        #expect(try await loading.value.reply.ok)
        var answer = try await playing(agent, first.path)
        #expect(answer.wallpaper?.mutedByRule == true && answer.wallpaper?.muted == false, "\(String(describing: answer.wallpaper?.mutedByRule))")
        #expect(occurrences(of: caughtUp, in: agent.log) == 1, "the renderer was told before it played: \(agent.log.suffix(900))")
        #expect(try await soundSquare(agent, wanted: false, "review-load-silenced") != true, "the scene plays its sound although the rule silences it")

        // The other direction: the rule ends while the next wallpaper is loading silenced.
        let next = Task { try await agent.request(["set", second.path, "--sound"]) }
        #expect(await waitForLog(agent, "loading scene \"Test pattern\"", count: 2), "\(agent.log.suffix(600))")
        #expect(occurrences(of: "with its sound on", in: agent.log) == 1, "the second scene is made silenced")
        try rules(agent, ["audioOutput": true])
        #expect(try await next.value.reply.ok)
        answer = try await playing(agent, second.path)
        #expect(answer.wallpaper?.mutedByRule == nil && answer.wallpaper?.muted == false)
        #expect(occurrences(of: caughtUp, in: agent.log) == 2, "\(agent.log.suffix(900))")
        #expect(try await soundSquare(agent, wanted: true, "review-load-sounds") != false, "the scene stays silent although nothing silences it")

        // A fade: the renderer that is prepared behind the one that shows is told too.
        let list = try agent.send(["request": "set-playlist", "playlist": [
            "name": "Fade", "transition": "fade", "transitionSeconds": 0.5,
            "items": [["key": "a", "path": second.path, "muted": false], ["key": "b", "path": first.path, "muted": false]],
        ] as [String: Any]])
        #expect(list.ok, "\(list.error ?? "")")
        var (shows, listed) = try await agent.waitForStatus(timeout: 30) {
            $0.display?.playing == true && $0.wallpaper?.playlistKey == "a" && $0.scene?.host == "running"
        }
        #expect(shows && listed.wallpaper?.mutedByRule == nil, "\(String(describing: listed.wallpaper?.playlistKey))")
        try await Task.sleep(nanoseconds: 900_000_000)   // a fade to the list's first item is over
        let fades = occurrences(of: "for a fade (with its sound on)", in: agent.log)
        let step = Task { try await agent.request(["next"]) }
        #expect(await waitForLog(agent, "for a fade (with its sound on)", count: fades + 1), "\(agent.log.suffix(900))")
        try rules(agent, ["audioOutput": false])
        #expect(try await step.value.reply.ok)
        (shows, listed) = try await agent.waitForStatus(timeout: 30) {
            $0.display?.playing == true && $0.wallpaper?.playlistKey == "b" && $0.scene?.host == "running"
        }
        #expect(shows && listed.wallpaper?.mutedByRule == true, "\(String(describing: listed.wallpaper?.playlistKey))")
        #expect(occurrences(of: caughtUp, in: agent.log) == 3, "\(agent.log.suffix(900))")
        try await Task.sleep(nanoseconds: 900_000_000)   // the fade is over
        #expect(try await soundSquare(agent, wanted: false, "review-fade-silenced") != true, "the scene that faded in plays its sound")
        // And it follows the rule from then on, while it runs.
        try rules(agent, ["audioOutput": true])
        #expect(try await soundSquare(agent, wanted: true, "review-fade-sounds") != false)
        #expect(!agent.log.contains("did not take the sound"), "\(agent.log.suffix(900))")
        await agent.quit()
    }

    // MARK: A web page is silenced without being loaded again

    /// A page with a media element and nothing that plays. `busy` milliseconds of script before
    /// the page has loaded stand for a page that takes its time.
    static func soundPage(in folder: URL, name: String, title: String, busy: Int = 0) throws -> URL {
        let item = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try "{\"type\":\"web\",\"file\":\"index.html\",\"title\":\"\(title)\"}".write(to: item.appendingPathComponent("project.json"),
                                                                                    atomically: true, encoding: .utf8)
        try """
        <!doctype html><html><head><meta charset="utf-8"><script>
        var began = Date.now();
        while (Date.now() - began < \(busy)) {}
        </script></head><body style="margin:0;background:#123"><audio id="a"></audio>
        <iframe id="inner" src="inner.html" style="width:10px;height:10px;border:0"></iframe>
        </body></html>
        """.write(to: item.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try "<!doctype html><html><body><audio id=\"b\"></audio></body></html>"
            .write(to: item.appendingPathComponent("inner.html"), atomically: true, encoding: .utf8)
        return item
    }

    @Test func aMuteByRuleSilencesAPageWhileItGoesOnAndNeverLoadsItAgain() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let page = try Self.soundPage(in: agent.runtime, name: "page", title: "Sound page")
        let slow = try Self.soundPage(in: agent.runtime, name: "slow", title: "Slow page", busy: 2500)
        func web(_ answer: TestAgent.Answer) -> WebStatus? { answer.wallpaper?.renderer?.web }
        func loads() -> Int { occurrences(of: "showing web \"Sound page\"", in: agent.log) }

        #expect(try await agent.request(["set", page.path, "--sound"]).reply.ok)
        var (met, answer) = try await agent.waitForStatus { $0.display?.playing == true && $0.wallpaper?.renderer?.web?.volume == 1 }
        #expect(met && web(answer)?.silenced == nil && answer.wallpaper?.muted == false, "\(String(describing: web(answer)?.volume))")
        #expect(loads() == 1)
        let loadedAt = try #require(answer.wallpaper?.position)

        // whenFocused=mute: the page's own answer says factor 0, and it was not loaded again.
        try rules(agent, ["whenFocused": "mute"])
        try agent.hook("conditions", ["focused": true])
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.silenced == true && $0.wallpaper?.renderer?.web?.volume == 0 }
        #expect(met, "the page is silenced: \(String(describing: web(answer)?.silenced)) \(String(describing: web(answer)?.volume))")
        #expect(answer.wallpaper?.mutedByRule == true && answer.wallpaper?.muted == false && answer.display?.playing == true)
        #expect(answer.wallpaper?.options?.volume == 1, "the option is what the owner set")
        #expect(loads() == 1 && (answer.wallpaper?.renderer?.notes ?? []).allSatisfy { !$0.contains("loading the page again") })
        // The option `volume` changed meanwhile is kept for the end of the silence.
        #expect(try await agent.request(["set-options", "volume=0.25"]).reply.ok)
        try await Task.sleep(nanoseconds: 400_000_000)
        answer = try await agent.status()
        #expect(web(answer)?.volume == 0 && web(answer)?.silenced == true && answer.wallpaper?.options?.volume == 0.25)
        // 5 s after the condition ended the sound is back, with that volume: still the same load.
        try agent.hook("conditions", ["focused": false])
        try agent.hook("clock", ["advance": 4.5])
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(web(try await agent.status())?.silenced == true)
        try agent.hook("clock", ["advance": 0.6])
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.silenced == nil && $0.wallpaper?.renderer?.web?.volume == 0.25 }
        #expect(met, "the page sounds again: \(String(describing: web(answer)?.silenced)) \(String(describing: web(answer)?.volume))")
        #expect(answer.wallpaper?.mutedByRule == nil && loads() == 1)
        #expect((answer.wallpaper?.position ?? 0) > loadedAt, "the page went on all the while")
        #expect(agent.log.contains("the page is silenced: its volume factor is 0") && agent.log.contains("the page sounds again"))
        try rules(agent, ["whenFocused": NSNull()])

        // The owner's own switch, changed while a rule silences the page: nothing is loaded
        // until the silence ends, then the page is loaded once with his value.
        try rules(agent, ["audioOutput": false])
        (met, _) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.silenced == true }
        #expect(met)
        #expect(try await agent.request(["mute"]).reply.ok)
        try await Task.sleep(nanoseconds: 400_000_000)
        answer = try await agent.status()
        #expect(answer.wallpaper?.muted == true && loads() == 1, "kept; the page is silent either way")
        try rules(agent, ["audioOutput": true])
        (met, answer) = try await agent.waitForStatus {
            $0.display?.playing == true && ($0.wallpaper?.renderer?.notes ?? []).contains { $0.contains("the sound was switched off by loading the page again") }
        }
        #expect(met, "\(String(describing: answer.wallpaper?.renderer?.notes))")
        #expect(loads() == 2 && answer.wallpaper?.muted == true && web(answer)?.silenced == nil)
        #expect(try await agent.request(["stop"]).reply.ok)

        // The rule goes off while a page loads: its page was made with the sound allowed, is
        // told before it plays, and is loaded once.
        let loading = Task { try await agent.request(["set", slow.path, "--sound"]) }
        #expect(await waitForLog(agent, "loading web \"Slow page\" with its sound on"), "\(agent.log.suffix(600))")
        try rules(agent, ["audioOutput": false])
        #expect(try await loading.value.reply.ok)
        (met, answer) = try await agent.waitForStatus { $0.display?.playing == true && $0.wallpaper?.renderer?.web?.volume == 0 }
        #expect(met && web(answer)?.silenced == true && answer.wallpaper?.mutedByRule == true && answer.wallpaper?.muted == false,
                "\(String(describing: web(answer)?.silenced)) \(String(describing: web(answer)?.volume))")
        #expect(occurrences(of: "what silences the wallpaper changed while it was loading", in: agent.log) == 1, "\(agent.log.suffix(900))")
        #expect(occurrences(of: "showing web \"Slow page\"", in: agent.log) == 1)
        // A page that is loaded while the rule silences it is made silenced, and sounds when the rule ends.
        #expect(try await agent.request(["set", page.path, "--sound"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.source == page.path && $0.wallpaper?.renderer?.web?.volume == 0 }
        #expect(met && web(answer)?.silenced == true)
        try rules(agent, ["audioOutput": true])
        (met, answer) = try await agent.waitForStatus { $0.wallpaper?.renderer?.web?.silenced == nil && $0.wallpaper?.renderer?.web?.volume == 1 }
        #expect(met, "\(String(describing: web(answer)?.volume))")
        #expect(loads() == 3, "one load for the set, none for the rule")
        #expect(!agent.log.contains("did not take the sound"), "\(agent.log.suffix(900))")
        await agent.quit()
    }

    // MARK: The screensaver's own wallpaper

    @Test func audioOutputOffSilencesTheScreensaversOwnWallpaperToo() async throws {
        let agent = try agent(["DRIFTGLASS_TEST_IDLE": "0", "DRIFTGLASS_TEST_MEDIA": "none"])
        try await agent.start(["--no-restore"])
        let own = try TestWallpapers.patternScene(in: agent.runtime, name: "own")
        let saver = try TestWallpapers.patternScene(in: agent.runtime, name: "saver")
        func status() async throws -> ScreensaverStatus { try #require(try await agent.status().reply.state.screensaver) }
        #expect(try await agent.request(["set", own.path, "--sound"]).reply.ok)
        _ = try await playing(agent, own.path)

        try rules(agent, ["audioOutput": false])
        #expect(try agent.send(["request": "set-screensaver", "screensaver": ["source": ["path": saver.path, "muted": false]]]).ok)
        var start = try agent.send(["request": "screensaver", "action": "start"])
        #expect(start.ok, "\(start.error ?? "")")
        var shown = try #require(start.state.screensaver)
        #expect(shown.active && shown.shows == "item" && shown.silencedBy == ["audioOutput"], "\(String(describing: shown.silencedBy))")
        var window = try #require(shown.windows?.first?.windowNumber)
        #expect(try await soundSquare(agent, window: window, wanted: false, "review-saver-silenced") != true,
                "the screensaver's wallpaper plays its sound although «Вывод звука» is off")
        #expect(occurrences(of: "silenced by the rules (audioOutput)", in: agent.log) == 1, "its own session was told: \(agent.log.suffix(900))")
        // The rule reaches it while it shows, in both directions.
        try rules(agent, ["audioOutput": true])
        #expect(try await status().silencedBy == nil)
        #expect(try await soundSquare(agent, window: window, wanted: true, "review-saver-sounds") != false, "the screensaver's wallpaper stays silent")
        try rules(agent, ["audioOutput": false])
        #expect(try await status().silencedBy == ["audioOutput"])
        #expect(try await soundSquare(agent, window: window, wanted: false, "review-saver-silenced-again") != true)
        #expect(try agent.send(["request": "screensaver", "action": "stop"]).ok)
        var (met, _) = try await agent.waitForStatus(timeout: 15) { $0.reply.state.screensaver?.active == false && $0.display?.playing == true }
        #expect(met)
        try rules(agent, ["audioOutput": true])

        // Another program's sound mutes it where the rule says so; an application in front does not.
        if AgentRules.otherAudioSupported {
            try rules(agent, ["whenOtherAudio": "mute", "whenFocused": "mute"])
            try agent.hook("conditions", ["otherAudio": true, "focused": true])
            start = try agent.send(["request": "screensaver", "action": "start"])
            shown = try #require(start.state.screensaver)
            #expect(shown.active && shown.silencedBy == ["whenOtherAudio"], "\(String(describing: shown.silencedBy))")
            window = try #require(shown.windows?.first?.windowNumber)
            #expect(try await soundSquare(agent, window: window, wanted: false, "review-saver-other-audio") != true)
            try agent.hook("conditions", ["otherAudio": false])
            try agent.hook("clock", ["advance": 5.2])
            (met, _) = try await agent.waitForStatus { $0.reply.state.screensaver?.silencedBy == nil }
            #expect(met, "5 s after the other program stopped the screensaver sounds again")
            #expect(try await soundSquare(agent, window: window, wanted: true, "review-saver-other-audio-over") != false)
            #expect(try agent.send(["request": "screensaver", "action": "stop"]).ok)
            (met, _) = try await agent.waitForStatus(timeout: 15) { $0.reply.state.screensaver?.active == false }
            #expect(met)
            try agent.hook("conditions", ["focused": false])
            try rules(agent, ["whenOtherAudio": NSNull(), "whenFocused": NSNull()])
        }

        // The screensaver that shows the display's own wallpaper is in front of everything:
        // the application that was in front when it began neither holds nor silences it.
        try rules(agent, ["whenFocused": "pause"])
        try agent.hook("conditions", ["focused": true])
        var held: TestAgent.Answer
        (met, held) = try await agent.waitForStatus { $0.display?.pauseReasons == ["app-focused"] }
        #expect(met, "\(String(describing: held.display?.pauseReasons))")
        #expect(try agent.send(["request": "set-screensaver", "screensaver": ["source": "current"]]).ok)
        start = try agent.send(["request": "screensaver", "action": "start"])
        #expect(start.ok && start.state.screensaver?.shows == "current", "\(start.error ?? "")")
        (met, held) = try await agent.waitForStatus { $0.display?.playing == true && $0.display?.pauseReasons == [] }
        #expect(met, "the screensaver plays the wallpaper: \(String(describing: held.display?.pauseReasons))")
        #expect(held.display?.playback?.conditions.focused == false)
        #expect(try agent.send(["request": "screensaver", "action": "stop"]).ok)
        (met, held) = try await agent.waitForStatus { $0.reply.state.screensaver?.active == false && $0.display?.pauseReasons == ["app-focused"] }
        #expect(met, "after it the rule holds the wallpaper again: \(String(describing: held.display?.pauseReasons))")
        await agent.quit()
    }

    // MARK: The real menu

    /// The round's report had the two lists of the menu only as entries of the model (the hook
    /// `menu`). Here the menu is the real `NSMenu` the menu-bar item gets, built by the same
    /// code off screen (it belongs to no status item and is never shown), read back from its
    /// items, and an item of a submenu is sent the way AppKit sends a click.
    @Test func theRealMenuHasTheTwoListsAsSubmenusAndTheirItemsWork() async throws {
        let agent = try agent()
        try await agent.start(["--no-restore"])
        let first = try TestWallpapers.patternScene(in: agent.runtime, name: "first")
        let second = try TestWallpapers.patternScene(in: agent.runtime, name: "second")
        /// What `fill` makes of an entry: a line without an action and without a submenu is not enabled.
        func shape(_ entries: [[String: Any]]) -> [String] {
            entries.map { entry in
                if entry["separator"] as? Bool == true { return "--" }
                let children = entry["children"] as? [[String: Any]]
                let enabled = (entry["enabled"] as? Bool ?? false) && (entry["action"] != nil || children != nil)
                return "\(entry["title"] as? String ?? "?")|\(entry["action"] as? String ?? "-")|\(enabled)"
                    + (children.map { "{" + shape($0).joined(separator: ";") + "}" } ?? "")
            }
        }
        func model() throws -> [[String: Any]] { try #require(try agent.hook("menu")["menu"] as? [[String: Any]]) }
        func real() throws -> [[String: Any]] { try #require(try agent.hook("menu-items")["menu"] as? [[String: Any]]) }
        // (The real item's own enabled flag already is what `fill` made of it.)
        func realShape() throws -> [String] {
            func plain(_ entries: [[String: Any]]) -> [String] {
                entries.map { entry in
                    if entry["separator"] as? Bool == true { return "--" }
                    let children = entry["children"] as? [[String: Any]]
                    return "\(entry["title"] as? String ?? "?")|\(entry["action"] as? String ?? "-")|\(entry["enabled"] as? Bool ?? false)"
                        + (children.map { "{" + plain($0).joined(separator: ";") + "}" } ?? "")
                }
            }
            return plain(try real())
        }
        // Without a file: both submenus are there, each with its one grey line.
        #expect(try realShape() == shape(try model()))
        var items = try real()
        for title in ["Недавние обои", "Сохраненные списки воспроизведения"] {
            let entry = try #require(items.first { $0["title"] as? String == title }, "the real menu has no item \(title)")
            let children = try #require(entry["children"] as? [[String: Any]], "\(title) has no submenu")
            #expect(entry["enabled"] as? Bool == true && children.count == 1 && children[0]["enabled"] as? Bool == false, "\(children)")
        }

        let playlist: [String: Any] = ["name": "Pair", "mode": "manual", "items": [["key": "a", "path": first.path], ["key": "b", "path": second.path]]]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: [
            "playlists": [["name": "Пара", "playlist": playlist]],
            "recent": [["title": "Второй", "kind": "wallpaper", "payload": ["path": second.path]],
                       ["title": "Пара", "kind": "playlist", "payload": playlist]],
        ] as [String: Any]), as: UTF8.self)
        let temporary = agent.runtime.appendingPathComponent("agent-catalog.json.tmp")
        try Data(text.utf8).write(to: temporary)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        #expect(rename(temporary.path, agent.runtime.appendingPathComponent("agent-catalog.json").path) == 0)

        #expect(try realShape() == shape(try model()))
        items = try real()
        let recent = try #require(items.first { $0["title"] as? String == "Недавние обои" }?["children"] as? [[String: Any]])
        #expect(recent.map { $0["title"] as? String } == ["Второй", "Плейлист: Пара"] && recent.map { $0["action"] as? String } == ["recent:0", "recent:1"])
        #expect(recent.allSatisfy { $0["enabled"] as? Bool == true })
        let saved = try #require(items.first { $0["title"] as? String == "Сохраненные списки воспроизведения" }?["children"] as? [[String: Any]])
        #expect(saved.map { $0["title"] as? String } == ["Пара"] && saved.map { $0["action"] as? String } == ["saved-playlist:0"])

        // The items themselves: target and selector, as a click sends them.
        try agent.hook("menu-item-click", ["action": "recent:0"])
        var answer = try await playing(agent, second.path)
        #expect(answer.display?.playlist == nil)
        try agent.hook("menu-item-click", ["action": "saved-playlist:0"])
        answer = try await playing(agent, first.path)
        #expect(answer.display?.playlist?.name == "Pair" && answer.display?.playlist?.count == 2)
        // Nothing but the two lists is clicked this way, and no item that is not there.
        #expect(try agent.raw(#"{"request":"test-hook","hook":"menu-item-click","action":"show-installed"}"#)["ok"] as? Bool == false)
        #expect(try agent.raw(#"{"request":"test-hook","hook":"menu-item-click","action":"recent:7"}"#)["ok"] as? Bool == false)
        await agent.quit()
    }

    // MARK: The option audio

    @Test func switchingTheOptionAudioOffHandsThePageSilenceOnce() async throws {
        let agent = try TestAgent(environment: ["DRIFTGLASS_TEST_HOOKS": "1", "DRIFTGLASS_TEST_POWER": "ac", "DRIFTGLASS_TEST_AUDIO": "tone:440@-6"])
        try await agent.start(["--no-restore"])
        // The page asks for `silence.txt` each time a block of zeros follows blocks with sound:
        // the agent counts the request, so the test sees what the page's listener really got.
        let item = agent.runtime.appendingPathComponent("visualiser", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try #"{"type":"web","file":"index.html","title":"Visualiser"}"#.write(to: item.appendingPathComponent("project.json"), atomically: true, encoding: .utf8)
        try "silence".write(to: item.appendingPathComponent("silence.txt"), atomically: true, encoding: .utf8)
        try """
        <!doctype html><html><body style="margin:0;background:#123"><script>
        var heard = false;
        window.wallpaperRegisterAudioListener(function (values) {
          var most = 0;
          for (var i = 0; i < values.length; i += 1) { if (values[i] > most) { most = values[i]; } }
          if (most > 0.05) { heard = true; return; }
          if (heard && most === 0) { heard = false; fetch('silence.txt').catch(function () {}); }
        });
        </script></body></html>
        """.write(to: item.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        func answered(_ answer: TestAgent.Answer) -> Int { answer.wallpaper?.renderer?.web?.files?.answered ?? -1 }

        #expect(try await agent.request(["set", item.path]).reply.ok)
        var (met, answer) = try await agent.waitForStatus {
            ($0.reply.state.audio?.capturing ?? false) && ($0.reply.state.audio?.listeners ?? 0) == 1 && ($0.reply.state.audio?.deliveries ?? 0) > 30
        }
        #expect(met, "the page hears the tone: \(String(describing: answer.reply.state.audio))")
        try await Task.sleep(nanoseconds: 500_000_000)
        let before = answered(try await agent.status())
        #expect(before >= 1, "the page itself was answered")

        // «Запись звука» off for this wallpaper: one block of zeros, then nothing more.
        #expect(try await agent.request(["set-options", "audio=false"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { answered($0) == before + 1 }
        #expect(met, "the page got silence: \(answered(answer)) requests answered, \(before) before")
        #expect(answer.reply.state.audio?.listeners == 0 && answer.wallpaper?.options?.audio == false)
        let deliveries = try #require(answer.reply.state.audio?.deliveries)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        answer = try await agent.status()
        #expect(answer.reply.state.audio?.deliveries == deliveries && answered(answer) == before + 1, "nothing after the silence")
        // On again it hears the tone, and off again it gets silence again.
        #expect(try await agent.request(["set-options", "audio=true"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { ($0.reply.state.audio?.deliveries ?? 0) > deliveries + 20 && $0.reply.state.audio?.capturing == true }
        #expect(met && answered(answer) == before + 1, "\(String(describing: answer.reply.state.audio))")
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(try await agent.request(["set-options", "audio=false"]).reply.ok)
        (met, answer) = try await agent.waitForStatus { answered($0) == before + 2 }
        #expect(met, "\(answered(answer))")
        await agent.quit()
    }
}
