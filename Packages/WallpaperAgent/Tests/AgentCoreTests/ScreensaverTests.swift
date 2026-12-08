import Foundation
import Testing
@testable import AgentCore

/// The screensaver of increment 7 without a screen: the settings and their request, the state
/// machine, what blocks a start, the guard of a test agent, the readers of the idle time and of
/// the display-sleep assertions, the status, the menu and the client's commands.
@Suite("Screensaver: settings, state machine, readers")
struct ScreensaverTests {
    // MARK: Settings

    @Test func theDefaultsAreTheContracts() throws {
        let settings = ScreensaverSettings()
        #expect(!settings.enabled && settings.idleMinutes == 10 && settings.source == .current && settings.respectMedia)
        #expect(settings.idleThreshold == 600)
        // An empty or damaged file keeps the defaults name by name.
        let decoded = try JSONDecoder().decode(ScreensaverSettings.self, from: Data(#"{"idleMinutes":500,"enabled":true,"source":"nonsense"}"#.utf8))
        #expect(decoded == ScreensaverSettings(enabled: true))
        let empty = try JSONDecoder().decode(ScreensaverSettings.self, from: Data("{}".utf8))
        #expect(empty == ScreensaverSettings())
    }

    @Test func aSourceIsCurrentOrWhatSetTakes() throws {
        #expect(try ScreensaverSource.parse("current").get() == .current)
        let item = try ScreensaverSource.parse(["path": "/w/scene", "muted": false, "engine": "WM", "options": ["fps": 24],
                                                "properties": ["speed": 3], "allowNetwork": true]).get()
        let parsed = try #require(item.item)
        #expect(parsed.path == "/w/scene" && !parsed.muted && parsed.engine == "wm" && parsed.options.fps == 24
            && parsed.properties["speed"] == .number(3) && parsed.allowNetwork && parsed.key == ScreensaverSource.itemKey)
        // Encoded without the inner key, and read back the same.
        let object = try #require(item.jsonObject as? [String: Any])
        #expect(object["key"] == nil && object["path"] as? String == "/w/scene")
        let data = try JSONEncoder().encode(ScreensaverSettings(source: item))
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("\"key\""), "\(text)")
        #expect(try JSONDecoder().decode(ScreensaverSettings.self, from: data).source == item)
        let current = String(decoding: try JSONEncoder().encode(ScreensaverSettings()), as: UTF8.self)
        #expect(current.contains(#""source":"current""#), "\(current)")

        #expect(ScreensaverSource.parse("mine").failureCode == .invalidProperty)
        #expect(ScreensaverSource.parse(5).failureCode == .badRequest)
        #expect(ScreensaverSource.parse(["path": "relative/path"]).failureCode == .badRequest)
        #expect(ScreensaverSource.parse(["muted": true]).failureMessage?.hasPrefix("source: ") == true)
    }

    @Test func theRequestChangesTheNamesGiven() throws {
        let changes = try ScreensaverChanges.parse(["enabled": true, "idleMinutes": 5]).get()
        let settings = changes.applied(to: ScreensaverSettings(respectMedia: false))
        #expect(settings == ScreensaverSettings(enabled: true, idleMinutes: 5, respectMedia: false))
        #expect(settings.differences(from: ScreensaverSettings()) == ["enabled", "idleMinutes", "respectMedia"])
        // Null: back to the default.
        let reset = try ScreensaverChanges.parse(["respectMedia": NSNull(), "idleMinutes": NSNull()]).get()
        #expect(reset.resets == ["respectMedia", "idleMinutes"] && reset.applied(to: settings) == ScreensaverSettings(enabled: true))
        // Refusals: the code of the rules.
        func code(_ object: Any) -> ErrorCode? { ScreensaverChanges.parse(object).failureCode }
        #expect(code(["sleep": 3]) == .badRequest)
        #expect(code([String: Any]()) == .badRequest)
        #expect(code("on") == .badRequest)
        #expect(code(["idleMinutes": 0]) == .invalidProperty)
        #expect(code(["idleMinutes": 121]) == .invalidProperty)
        #expect(code(["idleMinutes": 2.5]) == .invalidProperty)
        #expect(code(["idleMinutes": true]) == .invalidProperty)
        #expect(code(["enabled": 1]) == .invalidProperty)
        #expect(code(["respectMedia": "yes"]) == .invalidProperty)
        #expect(ScreensaverChanges.parse(["idleMinutes": 500]).failureMessage
            == "screensaver setting \"idleMinutes\" takes a whole number from 1 to 120, not 500")
        // The line goes over the socket and comes back the same.
        let request = ControlRequest.setScreensaver(screensaver: try ScreensaverChanges.parse(
            ["enabled": true, "source": ["path": "/w/v.mp4", "muted": true], "respectMedia": NSNull()]).get())
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
    }

    @Test func theRequestsParse() throws {
        #expect(try ControlRequest.parse(line: #"{"request":"screensaver","action":"start"}"#).get() == .screensaver(action: .start))
        #expect(try ControlRequest.parse(line: #"{"request":"screensaver","action":"stop"}"#).get() == .screensaver(action: .stop))
        #expect(ControlRequest.parse(line: #"{"request":"screensaver"}"#).failureCode == .badRequest)
        #expect(ControlRequest.parse(line: #"{"request":"screensaver","action":"show"}"#).failureCode == .badRequest)
        #expect(ControlRequest.parse(line: #"{"request":"set-screensaver"}"#).failureCode == .badRequest)
        #expect(ControlRequest.parse(line: #"{"request":"set-screensaver","screensaver":{"idleMinutes":0}}"#).failureCode == .invalidProperty)
        #expect(ControlRequest.screensaver(action: .stop).encodedLine() == #"{"action":"stop","request":"screensaver"}"#)
        #expect(ControlRequest.parse(line: #"{"request":"nope"}"#).failureMessage?.contains("set-screensaver, screensaver") == true)
    }

    // MARK: State machine

    @Test func itStartsByItselfAtTheIdleTimeAndEndsAtTheFirstInput() {
        var machine = ScreensaverMachine()
        let settings = ScreensaverSettings(enabled: true, idleMinutes: 1)
        #expect(machine.tick(now: 100, idle: 59, settings: settings, block: { nil }) == .none)
        #expect(machine.startsIn(idle: 59, settings: settings, block: nil) == 1)
        #expect(machine.tick(now: 101, idle: 60, settings: settings, block: { nil }) == .start)
        #expect(machine.phase == .starting && machine.isActive && !machine.byRequest && machine.starts == 1)
        #expect(machine.startsIn(idle: 60, settings: settings, block: nil) == nil, "absent while it shows")
        machine.didShow()
        #expect(machine.phase == .showing)
        // The idle time goes on growing: no input.
        #expect(machine.tick(now: 160, idle: 119, settings: settings, block: { nil }) == .none)
        // A key: the idle time drops.
        #expect(machine.tick(now: 161, idle: 0.02, settings: settings, block: { nil }) == .end(.input))
        machine.didEnd(.input)
        #expect(!machine.isActive && machine.lastEnd == .input && machine.ends == 1)
        // Input armed it again at once (the idle time is below the threshold).
        #expect(machine.tick(now: 162, idle: 1, settings: settings, block: { nil }) == .none)
        #expect(machine.startsIn(idle: 1, settings: settings, block: nil) == 59)
        #expect(machine.tick(now: 222, idle: 61, settings: settings, block: { nil }) == .start)
    }

    @Test func nothingStartsWhileSomethingBlocksAndTheBlockIsAskedOnlyAtTheThreshold() {
        var machine = ScreensaverMachine()
        let settings = ScreensaverSettings(enabled: true, idleMinutes: 2)
        var asked = 0
        for second in 0..<119 {
            _ = machine.tick(now: Double(second), idle: Double(second), settings: settings, block: { asked += 1; return .media })
        }
        #expect(asked == 0, "the assertions are not read before the threshold")
        #expect(machine.tick(now: 120, idle: 120, settings: settings, block: { asked += 1; return .media }) == .none)
        #expect(asked == 1 && machine.startsIn(idle: 120, settings: settings, block: .media) == nil)
        // The video ends: it starts at the next reading.
        #expect(machine.tick(now: 121, idle: 121, settings: settings, block: { nil }) == .start)
        // Switched off, it never starts by itself.
        var off = ScreensaverMachine()
        #expect(off.tick(now: 0, idle: 9999, settings: ScreensaverSettings(enabled: false), block: { nil }) == .none)
        #expect(off.startsIn(idle: 0, settings: ScreensaverSettings(enabled: false), block: .disabled) == nil)
    }

    @Test func afterAnEndThatWasNotInputItWaitsForInput() {
        var machine = ScreensaverMachine()
        let settings = ScreensaverSettings(enabled: true, idleMinutes: 1)
        #expect(machine.tick(now: 0, idle: 70, settings: settings, block: { nil }) == .start)
        machine.didShow()
        machine.didEnd(.request)
        // The idle time is still past the threshold: no new start, ever, without input.
        for second in 1...30 {
            #expect(machine.tick(now: Double(second), idle: 70 + Double(second), settings: settings, block: { nil }) == .none)
        }
        #expect(machine.waitsForInput(idle: 100, settings: settings))
        #expect(machine.startsIn(idle: 100, settings: settings, block: nil) == nil)
        // Input, then a new run of the idle time.
        #expect(machine.tick(now: 31, idle: 0.5, settings: settings, block: { nil }) == .none)
        #expect(!machine.waitsForInput(idle: 0.5, settings: settings))
        #expect(machine.tick(now: 91, idle: 60.5, settings: settings, block: { nil }) == .start)
    }

    @Test func inputWithinHalfASecondOfAStartThatWasAskedForDoesNotEndIt() {
        var machine = ScreensaverMachine()
        let settings = ScreensaverSettings()
        // The owner clicked «Показать сейчас» 0.1 s before the request arrived.
        let first = machine.requestStart(now: 1000)
        #expect(first && machine.byRequest && machine.isActive)
        let again = machine.requestStart(now: 1000.1)
        #expect(!again, "it shows already")
        machine.didShow()
        // He lets go of the button 0.3 s after the start: that input does not count.
        #expect(machine.tick(now: 1000.4, idle: 0.1, settings: settings, block: { nil }) == .none)
        #expect(machine.tick(now: 1001.0, idle: 0.7, settings: settings, block: { nil }) == .none)
        #expect(machine.tick(now: 1010.0, idle: 9.7, settings: settings, block: { nil }) == .none)
        // A move of the mouse 10 s later ends it.
        #expect(machine.tick(now: 1010.1, idle: 0.01, settings: settings, block: { nil }) == .end(.input))
        // Input at 0.6 s does.
        var other = ScreensaverMachine()
        _ = other.requestStart(now: 0)
        #expect(other.tick(now: 0.7, idle: 0.1, settings: settings, block: { nil }) == .end(.input))
        // A start by itself has no grace.
        var auto = ScreensaverMachine()
        #expect(auto.tick(now: 0, idle: 600, settings: ScreensaverSettings(enabled: true), block: { nil }) == .start)
        #expect(auto.tick(now: 0.2, idle: 0.1, settings: settings, block: { nil }) == .end(.input))
    }

    @Test func theBlocksComeInAFixedOrderAndARequestIgnoresOnlyItsOwn() {
        let on = ScreensaverSettings(enabled: true)
        var mediaAsked = false
        let media: () -> Bool = { mediaAsked = true; return true }
        #expect(ScreensaverConditions().block(settings: ScreensaverSettings(), mediaHeld: media) == .disabled)
        #expect(ScreensaverConditions(locked: true, displayAsleep: true).block(settings: on, mediaHeld: media) == .locked)
        #expect(ScreensaverConditions(displayAsleep: true, systemScreenSaver: true).block(settings: on, mediaHeld: media) == .displayAsleep)
        #expect(ScreensaverConditions(systemScreenSaver: true, hasWallpaper: false).block(settings: on, mediaHeld: media) == .systemScreenSaver)
        #expect(ScreensaverConditions(powerRuleHolds: true, hasWallpaper: false).block(settings: on, mediaHeld: media) == .noWallpaper)
        #expect(ScreensaverConditions(powerRuleHolds: true).block(settings: on, mediaHeld: media) == .battery)
        #expect(!mediaAsked, "the assertions are asked for last")
        #expect(ScreensaverConditions().block(settings: on, mediaHeld: media) == .media && mediaAsked)
        mediaAsked = false
        #expect(ScreensaverConditions().block(settings: ScreensaverSettings(enabled: true, respectMedia: false), mediaHeld: media) == nil)
        #expect(!mediaAsked)
        // A start the owner asks for: only what he could not see, or nothing to show.
        #expect(ScreensaverConditions(powerRuleHolds: true).requestBlock == nil)
        #expect(ScreensaverConditions(locked: true).requestBlock == .locked)
        #expect(ScreensaverConditions(hasWallpaper: false).requestBlock == .noWallpaper)
        #expect(ScreensaverBlock.allCases.filter(\.blocksRequest) == [.locked, .displayAsleep, .systemScreenSaver, .noWallpaper])
        #expect(ScreensaverBlock.allCases.map(\.rawValue) == ["disabled", "locked", "display-asleep", "system-screen-saver", "media",
                                                               "battery", "no-wallpaper"])
    }

    // MARK: The guard of a test agent

    @Test func aTestAgentsScreensaverTouchesNothingOfTheOwnersScreen() {
        let hidden = ScreensaverPresentation.plan(hiddenTestWindows: true, screenSaverLevel: 1000, hiddenLevel: -2147483625)
        #expect(hidden.level == -2147483625 && hidden.intendedLevel == 1000 && hidden.hidden)
        #expect(!hidden.activates && !hidden.hidesCursor && !hidden.returnsFront && !hidden.takesMouse && !hidden.joinsFullScreenSpaces)
        let real = ScreensaverPresentation.plan(hiddenTestWindows: false, screenSaverLevel: 1000, hiddenLevel: -2147483625)
        #expect(real.level == 1000 && real.activates && real.hidesCursor && real.returnsFront && real.takesMouse && real.joinsFullScreenSpaces)
        #expect(!real.hidden)
    }

    // MARK: Pause reason

    @Test func theScreensaverHoldsAWallpaperThatNobodySees() {
        var policy = PausePolicy()
        #expect(policy.handle(.screensaver(showing: true)) == .pause)
        #expect(policy.reasons == [.screensaver] && !policy.keepsPicture)
        #expect(policy.globalReasons == [.screensaver], "a display that appears meanwhile is held too")
        #expect(PausePolicy(reasons: [.user, .screensaver]).keepsPicture == false)
        #expect(policy.handle(.screensaver(showing: false)) == .play)
        #expect(MenuText.reason("screensaver") == "показывается заставка")
    }

    // MARK: Readers

    @Test func theIdleTimeOfTheRegistryIsNanoseconds() {
        #expect(SystemIdleTime.seconds(fromRegistryValue: NSNumber(value: 2_500_000_000 as UInt64)) == 2.5)
        var raw: UInt64 = 7_000_000_000
        let data = Data(bytes: &raw, count: 8)
        #expect(SystemIdleTime.seconds(fromRegistryValue: data) == 7)
        #expect(SystemIdleTime.seconds(fromRegistryValue: "x") == nil)
    }

    @Test func theFakeIdleTimeGrowsWithTheClock() {
        final class Clock: @unchecked Sendable { var now = 50.0 }
        let clock = Clock()
        let fake = FakeIdleTime(seconds: 10, clock: { clock.now })
        #expect(fake.idleSeconds() == 10)
        clock.now += 5
        #expect(fake.idleSeconds() == 15)
        fake.set(seconds: 0)
        #expect(fake.idleSeconds() == 0)
        clock.now += 1.5
        #expect(fake.idleSeconds() == 1.5)
        #expect(FakeIdleTime.parse("59.5") == 59.5 && FakeIdleTime.parse("-1") == nil && FakeIdleTime.parse("x") == nil)
        #expect(FakeDisplaySleepAssertions.parse("none") == .some(nil))
        #expect(FakeDisplaySleepAssertions.parse("held") == .some("test-player"))
        #expect(FakeDisplaySleepAssertions.parse("held:VLC") == .some("VLC"))
        #expect(FakeDisplaySleepAssertions.parse("maybe") == nil)
    }

    @Test func onlyDisplaySleepAssertionsOfOtherProcessesCount() {
        let byProcess: [Int32: [[String: Any]]] = [
            10: [["AssertType": "PreventUserIdleDisplaySleep", "AssertName": "Video Wake Lock", "AssertLevel": 255]],
            11: [["AssertType": "PreventUserIdleSystemSleep", "AssertName": "download", "AssertLevel": 255]],
            12: [["AssertType": "NoDisplaySleepAssertion", "AssertName": "old", "AssertLevel": 0]],
            13: [["AssertType": "PreventUserIdleDisplaySleep", "AssertName": "ours, on behalf", "AssertionOnBehalfOfPID": 99]],
            99: [["AssertType": "PreventUserIdleDisplaySleep", "AssertName": "the agent's own player"]],
            14: [["AssertType": "NoDisplaySleepAssertion", "AssertName": "legacy"]],
        ]
        let holders = SystemDisplaySleepAssertions.displaySleepHolders(byProcess, excluding: [99], processName: { "p\($0)" })
        #expect(holders == [DisplaySleepHolder(pid: 10, process: "p10", name: "Video Wake Lock", type: "PreventUserIdleDisplaySleep"),
                            DisplaySleepHolder(pid: 14, process: "p14", name: "legacy", type: "NoDisplaySleepAssertion")])
        let fake = FakeDisplaySleepAssertions(held: "VLC")
        #expect(fake.holders(excluding: []).map(\.process) == ["VLC"] && fake.sourceName == "test-hook")
    }

    /// The real readers answer without a permission and cost next to nothing (a measurement:
    /// the numbers are printed).
    @Test func theRealReadersAnswerAndCostNextToNothing() {
        let idle = SystemIdleTime()
        let first = idle.idleSeconds()
        #expect(first != nil && (first ?? -1) >= 0, "HIDIdleTime is readable: \(String(describing: first))")
        let count = 2000
        var start = MonotonicClock.seconds()
        for _ in 0..<count { _ = idle.idleSeconds() }
        let perIdle = (MonotonicClock.seconds() - start) / Double(count)
        let assertions = SystemDisplaySleepAssertions()
        start = MonotonicClock.seconds()
        var holders: [DisplaySleepHolder] = []
        for _ in 0..<100 { holders = assertions.holders(excluding: [getpid()]) }
        let perAssertions = (MonotonicClock.seconds() - start) / 100
        print("MEASURE screensaver readers: HIDIdleTime \(String(format: "%.1f", perIdle * 1_000_000)) µs per reading "
            + "(\(String(format: "%.4f", perIdle * 100)) % of a core at one a second, \(String(format: "%.3f", perIdle * 1000)) % at ten); "
            + "IOPMCopyAssertionsByProcess \(String(format: "%.0f", perAssertions * 1_000_000)) µs per reading; idle now \(String(format: "%.1f", first ?? -1)) s; "
            + "display-sleep holders now: \(holders.map { "\($0.process) (\($0.type))" })")
        #expect(perIdle < 0.001, "a reading of the idle time takes under a millisecond")
    }

    // MARK: Status, menu, client

    @Test func theStatusBlockHasTheContractsNames() throws {
        var status = ScreensaverStatus(settings: ScreensaverSettings(enabled: true), active: false, idleSeconds: 12.3, startsIn: 587.7,
                                       blockedBy: nil, intendedLevel: 1000, hiddenTestWindows: true, idleSource: "test-hook", mediaSource: "system")
        var object = try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(status)) as? [String: Any])
        for name in ["enabled", "idleMinutes", "source", "respectMedia", "active", "idleSeconds", "startsIn"] {
            #expect(object[name] != nil, "\(name)")
        }
        #expect(object["blockedBy"] == nil && object["source"] as? String == "current")
        #expect(status.summary == "starts in 588 s")
        status.startsIn = nil
        status.blockedBy = "media"
        status.mediaHeldBy = ["VLC"]
        object = try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(status)) as? [String: Any])
        #expect(object["startsIn"] == nil && object["blockedBy"] as? String == "media")
        #expect(status.summary.contains("a video plays") && status.summary.contains("VLC"))
        status.blockedBy = nil
        status.active = true
        status.startedBy = "request"
        #expect(status.summary == "showing, started on request")
        // In the reply.
        let state = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0),
                               screensaver: status)
        let reply = try ControlReply.decode(line: ControlReply(failure: nil, state: state).encodedLine())
        #expect(reply.state.screensaver == status)
    }

    /// Increment 11: the menu is Wallpaper Engine's. The screensaver has no switch in it any
    /// more; «Изменить заставку» opens the window at the screensaver, whatever its state.
    @Test func theMenuOpensTheScreensaversPlaceInTheWindow() {
        let base = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0))
        var status = ScreensaverStatus(settings: ScreensaverSettings(), active: false, idleSeconds: 0, startsIn: nil, blockedBy: .disabled,
                                       intendedLevel: 1000, hiddenTestWindows: false, idleSource: "system", mediaSource: "system")
        status.enabled = true
        status.active = true
        var state = base
        state.screensaver = status
        let bundle = URL(fileURLWithPath: "/Applications/Driftglass.app")
        for candidate in [base, state] {
            let entries = StatusMenu.entries(state: candidate, appBundle: bundle)
            #expect(entries.contains { $0.title == "Изменить заставку" && $0.action == "show-screensaver" && $0.enabled })
            #expect(!entries.contains { $0.action?.hasPrefix("screensaver-") == true }, "no switch and no show-now in the menu")
            #expect(entries.last?.action == "quit")
        }
        #expect(StatusMenu.opening(action: "show-screensaver", appBundle: bundle)?.arguments == ["--show", "screensaver"])
    }

    @Test func theClientsCommands() throws {
        func parse(_ arguments: [String]) throws -> ClientInvocation {
            try ClientInvocation.parse(arguments, currentDirectory: "/work", home: "/home/me")
        }
        #expect(try parse(["screensaver"]).action == .screensaver)
        #expect(try parse(["screensaver", "start"]).action == .request(.screensaver(action: .start)))
        #expect(try parse(["screensaver", "start"]).effectiveTimeout > 600)
        #expect(try parse(["screensaver", "stop"]).action == .request(.screensaver(action: .stop)))
        #expect(throws: UsageError.self) { try parse(["screensaver", "now"]) }
        #expect(try parse(["set-screensaver", "enabled=true", "idleMinutes=5"]).action
            == .request(.setScreensaver(screensaver: ScreensaverChanges(enabled: true, idleMinutes: 5))))
        #expect(try parse(["set-screensaver", "source=current", "respectMedia=null"]).action
            == .request(.setScreensaver(screensaver: ScreensaverChanges(source: .current, resets: ["respectMedia"]))))
        let item = try parse(["set-screensaver", "source=walls/sea", "--sound", "--engine", "mirage", "--option", "fps=24", "--property", "speed=2"])
        guard case .request(.setScreensaver(let changes)) = item.action, case .item(let chosen)? = changes.source else {
            Issue.record("not an item: \(item.action)")
            return
        }
        #expect(chosen.path == "/work/walls/sea" && !chosen.muted && chosen.engine == "mirage" && chosen.options.fps == 24
            && chosen.properties["speed"] == .number(2))
        #expect(throws: UsageError.self) { try parse(["set-screensaver", "idleMinutes=0"]) }
        #expect(throws: UsageError.self) { try parse(["set-screensaver"]) }
        #expect(throws: UsageError.self) { try parse(["set-screensaver", "enabled=true", "--sound"]) }
        #expect(throws: UsageError.self) { try parse(["screensaver", "start", "--display", "1"]) }
        #expect(ClientInvocation.usage.contains("set-screensaver") && ClientInvocation.usage.contains("screensaver [start|stop]"))
    }

    @Test func theSettingsAreSavedWithTheState() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dg-ss-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var state = PersistedState()
        let item = try ScreensaverSource.parse(["path": "/w/v.mp4", "options": ["volume": 0.5]]).get()
        state.screensaver = ScreensaverSettings(enabled: true, idleMinutes: 3, source: item, respectMedia: false)
        let url = folder.appendingPathComponent("agent-state.json")
        try state.save(to: url)
        #expect(try PersistedState.load(from: url).screensaver == state.screensaver)
        // A file of 0.6.1 has none.
        try Data(#"{"version":1,"displays":{}}"#.utf8).write(to: url)
        #expect(try PersistedState.load(from: url).screensaver == nil)
    }
}

private extension Result {
    var failureCode: ErrorCode? {
        guard case .failure(let error) = self else { return nil }
        return (error as? AgentCore.Failure)?.code ?? (error as? RequestError)?.code
    }

    var failureMessage: String? {
        guard case .failure(let error) = self else { return nil }
        return (error as? AgentCore.Failure)?.message ?? (error as? RequestError)?.message
    }
}

/// The screensaver's last resort (the coordinator's addition, 2026-11-29): when the main thread
/// does not end the screensaver within three seconds of an input, the agent ends.
@Suite("Screensaver watchdog")
struct ScreensaverWatchdogTests {
    /// The readings in order; the answers of `step`.
    private func run(_ logic: inout ScreensaverWatchdogLogic, _ readings: [(now: Double, idle: Double)]) -> [Bool] {
        readings.map { logic.step(now: $0.now, idle: $0.idle) }
    }

    @Test func anInputThatTheMainThreadDoesNotAnswerEndsTheAgentAfterThreeSeconds() {
        var logic = ScreensaverWatchdogLogic(startedAt: 100)
        // Idle since long before the start; an input at 104.9; 3.05 s after it, the end.
        let answers = run(&logic, [(100.25, 600.25), (104.5, 604.5), (105, 0.1), (107.5, 2.6), (107.95, 0.2)])
        #expect(answers == [false, false, false, false, true])
        #expect(logic.inputAt == 104.9)
    }

    @Test func theClickThatAskedForItDoesNotCount() {
        var logic = ScreensaverWatchdogLogic(startedAt: 100)
        // An input before the start, one 0.3 s after it (within the grace): neither counts.
        let early = run(&logic, [(100.2, 0.3), (100.4, 0.1)])
        #expect(early == [false, false] && logic.inputAt == nil)
        // An input at 100.9 counts; the end comes 3 s after it.
        let later = run(&logic, [(101, 0.1), (103.8, 2.9), (103.95, 3.05)])
        #expect(later == [false, false, true])
        #expect(logic.inputAt == 100.9)
    }

    @Test func withoutInputItNeverEnds() {
        var logic = ScreensaverWatchdogLogic(startedAt: 100)
        let readings = stride(from: 100.0, to: 700, by: 0.25).map { (now: $0, idle: 300 + ($0 - 100)) }
        #expect(!run(&logic, readings).contains(true))
        #expect(logic.inputAt == nil)
    }
}
