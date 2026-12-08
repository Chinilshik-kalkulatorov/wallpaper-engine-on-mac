import Testing
@testable import AgentCore

@Suite("Pause policy state machine")
struct PausePolicyTests {
    @Test func startsPlayingWithoutReasons() {
        let policy = PausePolicy()
        #expect(policy.shouldPlay)
        #expect(policy.orderedReasons.isEmpty)
    }

    @Test func occlusionPausesAndUncoveringResumes() {
        var policy = PausePolicy()
        #expect(policy.handle(.occlusionChanged(occluded: true)) == .pause)
        #expect(!policy.shouldPlay)
        #expect(policy.handle(.occlusionChanged(occluded: true)) == nil)
        #expect(policy.handle(.occlusionChanged(occluded: false)) == .play)
        #expect(policy.shouldPlay)
    }

    @Test func commandsAreIssuedOnlyOnTransitions() {
        var policy = PausePolicy()
        #expect(policy.handle(.userResume) == nil)
        #expect(policy.handle(.screenUnlocked) == nil)
        #expect(policy.handle(.userPause) == .pause)
        #expect(policy.handle(.userPause) == nil)
        #expect(policy.handle(.screenLocked) == nil)  // already paused
        #expect(policy.handle(.userResume) == nil)    // still locked
        #expect(policy.handle(.screenUnlocked) == .play)
    }

    @Test func lockAndUnlock() {
        var policy = PausePolicy()
        #expect(policy.handle(.screenLocked) == .pause)
        #expect(policy.orderedReasons == [.screenLocked])
        #expect(policy.handle(.screenUnlocked) == .play)
    }

    @Test func displaySleepAndWake() {
        var policy = PausePolicy()
        #expect(policy.handle(.displaysDidSleep) == .pause)
        #expect(policy.handle(.displaysDidWake) == .play)
    }

    @Test func aFullSleepCycleResumesOnlyAfterEverythingCleared() {
        var policy = PausePolicy()
        // Lid closed: lock, displays off, system sleep.
        #expect(policy.handle(.screenLocked) == .pause)
        #expect(policy.handle(.displaysDidSleep) == nil)
        #expect(policy.handle(.systemWillSleep) == nil)
        #expect(Set(policy.orderedReasons) == [.screenLocked, .displayAsleep, .systemAsleep])
        // Lid opened: the system and the display come back, but the lock screen is still up.
        #expect(policy.handle(.systemDidWake) == nil)
        #expect(policy.handle(.displaysDidWake) == nil)
        #expect(!policy.shouldPlay)
        #expect(policy.handle(.screenUnlocked) == .play)
    }

    @Test func userPauseSurvivesSystemEvents() {
        var policy = PausePolicy()
        #expect(policy.handle(.userPause) == .pause)
        policy.handle(.occlusionChanged(occluded: true))
        policy.handle(.occlusionChanged(occluded: false))
        policy.handle(.screenLocked)
        policy.handle(.screenUnlocked)
        policy.handle(.systemWillSleep)
        policy.handle(.systemDidWake)
        #expect(!policy.shouldPlay)
        #expect(policy.orderedReasons == [.user])
        #expect(policy.handle(.userResume) == .play)
    }

    @Test func fastUserSwitching() {
        var policy = PausePolicy()
        #expect(policy.handle(.sessionResignedActive) == .pause)
        #expect(policy.orderedReasons == [.sessionInactive])
        #expect(policy.handle(.sessionBecameActive) == .play)
    }

    @Test func syncRepairsAMissedUnlock() {
        var policy = PausePolicy()
        policy.handle(.screenLocked)
        policy.handle(.displaysDidSleep)
        policy.handle(.systemWillSleep)
        // The unlock and wake notifications never arrived; the watchdog reads the real state.
        #expect(policy.handle(.sync(locked: false, displayAsleep: false, sessionOnConsole: true)) == .play)
        #expect(policy.reasons.isEmpty)
    }

    @Test func syncCanAlsoPause() {
        var policy = PausePolicy()
        #expect(policy.handle(.sync(locked: true, displayAsleep: nil, sessionOnConsole: nil)) == .pause)
        #expect(policy.orderedReasons == [.screenLocked])
        var other = PausePolicy()
        #expect(other.handle(.sync(locked: nil, displayAsleep: nil, sessionOnConsole: false)) == .pause)
        #expect(other.orderedReasons == [.sessionInactive])
    }

    @Test func syncWithUnknownValuesChangesNothing() {
        var policy = PausePolicy(reasons: [.screenLocked, .occluded])
        #expect(policy.handle(.sync(locked: nil, displayAsleep: nil, sessionOnConsole: nil)) == nil)
        #expect(policy.reasons == [.screenLocked, .occluded])
    }

    @Test func syncNeverTouchesUserOrOcclusionReasons() {
        var policy = PausePolicy(reasons: [.user, .occluded])
        policy.handle(.sync(locked: false, displayAsleep: false, sessionOnConsole: true))
        #expect(policy.reasons == [.user, .occluded])
    }

    @Test func reasonsAreReportedInAStableOrder() {
        var policy = PausePolicy()
        policy.handle(.systemWillSleep)
        policy.handle(.screenLocked)
        policy.handle(.occlusionChanged(occluded: true))
        policy.handle(.userPause)
        #expect(policy.orderedReasons.map(\.rawValue) == ["user", "occluded", "locked", "system-asleep"])
    }

    @Test func globalReasonsExcludePerDisplayOnes() {
        let policy = PausePolicy(reasons: [.user, .occluded, .screenLocked, .displayAsleep])
        #expect(policy.globalReasons == [.screenLocked, .displayAsleep])
    }

    /// Whatever the order of events, playback runs exactly when no reason is left, and a command
    /// comes out exactly when that changes.
    @Test func invariantHoldsForEveryEventSequence() {
        let events: [PolicyEvent] = [
            .userPause, .userResume, .occlusionChanged(occluded: true), .occlusionChanged(occluded: false),
            .screenLocked, .screenUnlocked, .displaysDidSleep, .displaysDidWake, .systemWillSleep,
            .systemDidWake, .sessionResignedActive, .sessionBecameActive,
        ]
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var policy = PausePolicy()
            for _ in 0..<40 {
                let event = events.randomElement(using: &generator)!
                let before = policy.shouldPlay
                let command = policy.handle(event)
                #expect(policy.shouldPlay == policy.reasons.isEmpty)
                switch command {
                case .play?: #expect(!before && policy.shouldPlay)
                case .pause?: #expect(before && !policy.shouldPlay)
                case nil: #expect(before == policy.shouldPlay)
                }
            }
        }
    }
}
