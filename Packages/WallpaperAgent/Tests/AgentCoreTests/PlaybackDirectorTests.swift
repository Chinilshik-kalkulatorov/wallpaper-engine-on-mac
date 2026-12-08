import Foundation
import Testing
@testable import AgentCore

/// A stand-in for the display session: it carries out the director's commands on a player that is
/// either advancing or not, the way `DisplaySession` does with the real one.
private struct SessionModel {
    var director = PlaybackDirector()
    /// The current player, if there is one, and whether it is advancing.
    var playerAdvancing: Bool?
    /// Set when a command was issued without a player, or for a player that is not ready.
    var commandOutOfPlace = false

    mutating func apply(_ event: PolicyEvent) {
        guard let command = director.handle(event) else { return }
        if playerAdvancing == nil || director.phase != .ready { commandOutOfPlace = true }
        playerAdvancing = command == .play
    }

    mutating func beginStart() {
        director.beginStart()
        playerAdvancing = false  // a new player, not started yet
    }

    mutating func finishStart(occluded: Bool, ticket: PlaybackDirector.SetTicket?) {
        playerAdvancing = director.finishStart(occluded: occluded, ticket: ticket) == .play
    }

    mutating func stop() {
        director.stop()
        playerAdvancing = nil
    }
}

@Suite("Playback director: events around a start")
struct PlaybackDirectorTests {
    @Test func aPlayCommandDuringTheStartDoesNotReachThePlayer() {
        // The review's scenario: locked, `set`, unlocked while the player is getting ready, and the
        // window turns out to be covered.
        var model = SessionModel()
        model.apply(.screenLocked)
        let ticket = model.director.ticket(userRequest: true)
        model.beginStart()
        #expect(model.director.handle(.screenUnlocked) == nil)  // the policy would say "play"
        #expect(model.director.policy.shouldPlay)
        model.finishStart(occluded: true, ticket: ticket)
        #expect(model.playerAdvancing == false)
        #expect(model.director.policy.orderedReasons == [.occluded])
        // Later events keep player and policy together.
        model.apply(.userPause)
        model.apply(.screenLocked)
        #expect(model.playerAdvancing == false)
        model.apply(.occlusionChanged(occluded: false))
        model.apply(.screenUnlocked)
        #expect(model.playerAdvancing == false)  // still paused by the owner
        model.apply(.userResume)
        #expect(model.playerAdvancing == true)
    }

    @Test func theEndOfAStartAlwaysGivesACommand() {
        var visible = PlaybackDirector()
        visible.beginStart()
        #expect(visible.finishStart(occluded: false, ticket: nil) == .play)
        var covered = PlaybackDirector()
        covered.beginStart()
        #expect(covered.finishStart(occluded: true, ticket: nil) == .pause)
        var locked = PlaybackDirector(reasons: [.screenLocked])
        locked.beginStart()
        #expect(locked.finishStart(occluded: false, ticket: nil) == .pause)
    }

    @Test func noCommandWithoutAReadyPlayer() {
        var director = PlaybackDirector()
        #expect(director.phase == .idle)
        #expect(director.handle(.screenLocked) == nil)
        #expect(director.handle(.screenUnlocked) == nil)
        director.beginStart()
        #expect(director.handle(.userPause) == nil)
        #expect(director.handle(.userResume) == nil)
        director.abandonStart()  // the start failed
        #expect(director.phase == .idle)
        #expect(director.handle(.screenLocked) == nil)
        #expect(director.correction(isAdvancing: false) == nil)
    }

    @Test func anOwnersSetEndsAnEarlierPause() {
        var director = PlaybackDirector()
        _ = director.handle(.userPause)
        let ticket = director.ticket(userRequest: true)
        director.beginStart()
        #expect(director.finishStart(occluded: false, ticket: ticket) == .play)
        #expect(!director.policy.reasons.contains(.user))
    }

    @Test func aPauseThatArrivesAfterTheSetWins() {
        var director = PlaybackDirector()
        let ticket = director.ticket(userRequest: true)
        // The file is still being remuxed when the owner pauses.
        #expect(director.handle(.userPause) == nil)
        director.beginStart()
        #expect(director.finishStart(occluded: false, ticket: ticket) == .pause)
        #expect(director.policy.orderedReasons == [.user])
        // ... and a resume after that pause is honoured as well.
        var resumed = PlaybackDirector()
        let second = resumed.ticket(userRequest: true)
        _ = resumed.handle(.userPause)
        _ = resumed.handle(.userResume)
        resumed.beginStart()
        #expect(resumed.finishStart(occluded: false, ticket: second) == .play)
    }

    @Test func aRebuildOrARestoreKeepsAPauseRequest() {
        var rebuilt = PlaybackDirector()
        rebuilt.beginStart()
        _ = rebuilt.finishStart(occluded: false, ticket: nil)
        #expect(rebuilt.handle(.userPause) == .pause)
        // The watchdog rebuilds a failed player: no ticket.
        rebuilt.beginStart()
        #expect(rebuilt.finishStart(occluded: false, ticket: nil) == .pause)
        #expect(rebuilt.policy.reasons.contains(.user))

        var restored = PlaybackDirector()
        let ticket = restored.ticket(userRequest: false)
        _ = restored.handle(.userPause)
        _ = restored.handle(.userResume)
        _ = restored.handle(.userPause)
        restored.beginStart()
        #expect(restored.finishStart(occluded: false, ticket: ticket) == .pause)
        // Even with an unchanged pause count a restore does not clear the pause.
        var early = PlaybackDirector(reasons: [.user])
        let earlyTicket = early.ticket(userRequest: false)
        early.beginStart()
        #expect(early.finishStart(occluded: false, ticket: earlyTicket) == .pause)
    }

    @Test func aStopAfterTheSetWithdrawsIt() {
        var director = PlaybackDirector()
        let ticket = director.ticket(userRequest: true)
        #expect(director.admits(ticket))
        director.stop()
        #expect(!director.admits(ticket))
        // A request made after the stop is served again.
        let later = director.ticket(userRequest: true)
        #expect(director.admits(later))
        // Pausing does not withdraw a request.
        _ = director.handle(.userPause)
        #expect(director.admits(later))
    }

    @Test func theWatchdogCorrectsInBothDirections() {
        var director = PlaybackDirector()
        director.beginStart()
        #expect(director.correction(isAdvancing: true) == nil)  // not ready: hands off
        _ = director.finishStart(occluded: false, ticket: nil)
        #expect(director.correction(isAdvancing: true) == nil)
        #expect(director.correction(isAdvancing: false) == .play)
        _ = director.handle(.screenLocked)
        #expect(director.correction(isAdvancing: false) == nil)
        #expect(director.correction(isAdvancing: true) == .pause)
    }

    /// Random interleavings of system events, requests, starts, failed starts and stops. Whenever a
    /// wallpaper is shown, the player advances exactly when the policy says so; a player that is
    /// still starting never advances.
    @Test func playerAndPolicyNeverDisagree() {
        var generator = SystemRandomNumberGenerator()
        let events: [PolicyEvent] = [
            .userPause, .userResume, .occlusionChanged(occluded: true), .occlusionChanged(occluded: false),
            .screenLocked, .screenUnlocked, .displaysDidSleep, .displaysDidWake, .systemWillSleep, .systemDidWake,
            .sessionResignedActive, .sessionBecameActive,
            .sync(locked: false, displayAsleep: false, sessionOnConsole: true), .sync(locked: true, displayAsleep: nil, sessionOnConsole: nil),
        ]
        for _ in 0..<300 {
            var model = SessionModel()
            var ticket: PlaybackDirector.SetTicket?
            for _ in 0..<60 {
                switch Int.random(in: 0..<10, using: &generator) {
                case 0:
                    ticket = Bool.random(using: &generator) ? model.director.ticket(userRequest: Bool.random(using: &generator)) : nil
                    model.beginStart()
                case 1 where model.director.phase == .starting:
                    model.finishStart(occluded: Bool.random(using: &generator), ticket: ticket)
                case 2 where model.director.phase == .starting:
                    model.director.abandonStart()
                    model.playerAdvancing = nil
                case 3:
                    model.stop()
                default:
                    model.apply(events.randomElement(using: &generator)!)
                }
                switch model.director.phase {
                case .idle: #expect(model.playerAdvancing == nil)
                case .starting: #expect(model.playerAdvancing == false)
                case .ready:
                    #expect(model.playerAdvancing == model.director.policy.shouldPlay)
                    #expect(model.director.correction(isAdvancing: model.playerAdvancing ?? false) == nil)
                }
            }
            #expect(!model.commandOutOfPlace)
        }
    }
}

@Suite("Deadline")
struct DeadlineTests {
    @Test func aFastOperationReturnsItsValue() async {
        #expect(await Deadline.run(seconds: 5) { 42 } == 42)
    }

    @Test func aStuckOperationReleasesTheCallerAtTheDeadline() async {
        let started = Date()
        // How late a sleeper of the same length is woken right now. Every test of the package
        // starts at once on the same few threads, and the ones that wait for a child process
        // hold theirs: in the full run a 0.2 s sleep came back after 1.5 s on a good day and
        // after 2.1 s and 3.4 s on this Mac under load (review of round 2 of 1.0.0, when the
        // fixed bound of 2 s failed twice with nothing wrong with the deadline). That lateness
        // is the test run's, not the deadline's, so it is measured and allowed for. It is
        // counted from the moment the sleeper is made, not from the moment it begins to
        // sleep: in a run where the threads were taken for 2.2 s a sleeper began late and was
        // then woken on time, exactly as the deadline's own timer was.
        let control = Task { () -> Double in
            try? await Task.sleep(nanoseconds: 200_000_000)
            return max(0, Date().timeIntervalSince(started) - 0.2)
        }
        let value = await Deadline.run(seconds: 0.2) { () -> Int in
            // Ignores cancellation, like a read that never returns. (10 s, so that being
            // released at the deadline and being released when it ends stay far apart.)
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) { continuation.resume() }
            }
            return 1
        }
        let elapsed = Date().timeIntervalSince(started)
        let lateness = await control.value
        #expect(value == nil)
        #expect(elapsed < 2 + lateness, "released after \(elapsed) s; a sleeper of 0.2 s was \(lateness) s late")
        #expect(elapsed < 8, "released by the deadline, not by the end of the operation: \(elapsed) s")
    }

    @Test func theLimitsOfASetRequestAddUp() {
        #expect(TimeLimits.setRequest == 701)
        // The reference client waits longer than the agent can take.
        let invocation = ClientInvocation(action: .request(.set(path: "/a.webm", display: nil, muted: true)))
        #expect(invocation.effectiveTimeout == 720)
        #expect(invocation.effectiveTimeout > TimeLimits.setRequest)
    }
}
