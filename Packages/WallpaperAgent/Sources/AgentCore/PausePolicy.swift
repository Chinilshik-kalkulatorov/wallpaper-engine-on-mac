import Foundation

/// A reason for which playback on one display is held.
public enum PauseReason: String, CaseIterable, Codable, Sendable {
    /// The owner asked for it (control socket or menu).
    case user = "user"
    /// The wallpaper window is fully covered (or is not on the active Space).
    case occluded = "occluded"
    case screenLocked = "locked"
    case displayAsleep = "display-asleep"
    case systemAsleep = "system-asleep"
    /// Fast user switching moved this login session to the background.
    case sessionInactive = "session-inactive"
    /// The rule `onBattery` is `pause` and the Mac runs on battery (increment 4).
    case battery = "battery"
    /// The rule `lowPowerMode` is `pause` and Low Power Mode is on (increment 4).
    case lowPower = "low-power"
    /// The agent's screensaver shows another wallpaper over this display (increment 7): the
    /// display's own wallpaper is held, nothing of it plays, and it goes on where it was when the
    /// screensaver ends. Nobody sees the window meanwhile, so no picture is needed for the owner
    /// (a scene keeps a picture of its last frame all the same).
    case screensaver = "screensaver"
    /// Round 2 of 1.0.0 (capability `playback-rules`): the rule `whenFocused` is `pause` and
    /// another application is in front with a window on the display.
    case appFocused = "app-focused"
    /// The rule `whenFullscreen` is `pause` or `stop` and a window of another application fills
    /// the display.
    case fullscreen = "fullscreen"
    /// The rule `whenOtherAudio` is `pause` and another program plays sound.
    case otherAudio = "other-audio"
    /// Capability `stop-play`: the owner stopped playback (`stop-playback`, Windows «stop»). The
    /// renderer is unloaded and the wallpaper stays chosen; `play` loads it again.
    case stopped = "stopped"
    /// Round 3 of 1.0.0 (capability `app-rules`): an application rule holds the wallpaper (its
    /// action `pause`, `pauseall` or `stop`).
    case appRule = "app-rule"
}

/// Everything that can change whether a display should be playing.
public enum PolicyEvent: Equatable, Sendable {
    case userPause
    case userResume
    case occlusionChanged(occluded: Bool)
    case screenLocked
    case screenUnlocked
    case displaysDidSleep
    case displaysDidWake
    case systemWillSleep
    case systemDidWake
    case sessionResignedActive
    case sessionBecameActive
    /// A reading of the real system state, used at start and by the watchdog so that a missed
    /// notification cannot leave playback held forever. `nil` means "unknown, keep what you have".
    case sync(locked: Bool?, displayAsleep: Bool?, sessionOnConsole: Bool?)
    /// What the power rules say now (`AgentRules.powerReasons`): hold for the battery, hold for
    /// Low Power Mode.
    case power(battery: Bool, lowPower: Bool)
    /// The screensaver begins (true) or ends (false) to show a wallpaper of its own over the
    /// display (increment 7).
    case screensaver(showing: Bool)
    /// A playback rule begins or ends to hold the wallpaper: one of `app-focused`, `fullscreen`,
    /// `other-audio` and (round 3) `app-rule` (`PlaybackRules.ownReasons`).
    case rule(PauseReason, holds: Bool)
    /// `stop-playback`: playback is stopped until `play` (or a `set` of the owner).
    case userStop
    /// `play`: what `stop-playback` and `pause` asked for is over.
    case userPlay
}

public enum PlaybackCommand: Equatable, Sendable {
    case play
    case pause
}

/// The pause policy for one display, as a pure state machine: events in, at most one command out.
///
/// Playback runs exactly when no reason is present. A command is returned only on a transition, so
/// the caller never issues redundant `play()` or `pause()` calls.
public struct PausePolicy: Equatable, Sendable {
    public private(set) var reasons: Set<PauseReason>

    public init(reasons: Set<PauseReason> = []) {
        self.reasons = reasons
    }

    public var shouldPlay: Bool { reasons.isEmpty }

    /// True when the wallpaper is held and the owner can still see it: he paused it himself, or a
    /// power rule holds it, and nothing else (a covered desktop, the lock screen, sleep, another
    /// session) hides it. Only then is the last picture worth keeping on screen; in every other
    /// hold a renderer may drop it.
    public var keepsPicture: Bool { !reasons.isEmpty && reasons.isSubset(of: Self.visibleHolds) }

    /// Holds during which the window can still be seen.
    public static let visibleHolds: Set<PauseReason> = [.user, .battery, .lowPower, .appFocused, .otherAudio, .appRule]

    /// Reasons in a stable order, for status output.
    public var orderedReasons: [PauseReason] {
        PauseReason.allCases.filter { reasons.contains($0) }
    }

    /// The reasons that apply to every display and must be carried over to a display that appears
    /// later (lock, sleep, session, the power rules, the screensaver).
    public var globalReasons: Set<PauseReason> {
        reasons.intersection([.screenLocked, .displayAsleep, .systemAsleep, .sessionInactive, .battery, .lowPower, .screensaver])
    }

    @discardableResult
    public mutating func handle(_ event: PolicyEvent) -> PlaybackCommand? {
        let before = shouldPlay
        switch event {
        case .userPause:
            reasons.insert(.user)
        case .userResume:
            reasons.remove(.user)
        case .occlusionChanged(let occluded):
            set(.occluded, occluded)
        case .screenLocked:
            reasons.insert(.screenLocked)
        case .screenUnlocked:
            reasons.remove(.screenLocked)
        case .displaysDidSleep:
            reasons.insert(.displayAsleep)
        case .displaysDidWake:
            reasons.remove(.displayAsleep)
        case .systemWillSleep:
            reasons.insert(.systemAsleep)
        case .systemDidWake:
            // The lock and display reasons are cleared by their own events: after a wake the screen
            // can still be locked or dark.
            reasons.remove(.systemAsleep)
        case .sessionResignedActive:
            reasons.insert(.sessionInactive)
        case .sessionBecameActive:
            reasons.remove(.sessionInactive)
        case .sync(let locked, let displayAsleep, let sessionOnConsole):
            if let locked { set(.screenLocked, locked) }
            if let displayAsleep { set(.displayAsleep, displayAsleep) }
            if let sessionOnConsole { set(.sessionInactive, !sessionOnConsole) }
            // The process is running, so the system is awake.
            if displayAsleep == false { reasons.remove(.systemAsleep) }
        case .power(let battery, let lowPower):
            set(.battery, battery)
            set(.lowPower, lowPower)
        case .screensaver(let showing):
            set(.screensaver, showing)
        case .rule(let reason, let holds):
            if PlaybackRules.ownReasons.contains(reason) { set(reason, holds) }
        case .userStop:
            reasons.insert(.stopped)
        case .userPlay:
            reasons.remove(.stopped)
            reasons.remove(.user)
        }
        let after = shouldPlay
        if before == after { return nil }
        return after ? .play : .pause
    }

    private mutating func set(_ reason: PauseReason, _ present: Bool) {
        if present {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
    }
}
