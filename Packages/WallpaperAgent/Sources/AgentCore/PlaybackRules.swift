import CoreGraphics
import Foundation

// The playback rules of round 2 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract",
// capability `playback-rules`): what holds on a display (`DisplayConditions`), what the rules make
// of it (`PlaybackRules.outcome`), and the latch that takes a mute by rule back 5 s after its
// condition ended (`RuleMuteLatch`). Everything here is pure: the agent reads the conditions from
// the system (or from a test hook) and carries the outcome out.

/// What holds on one display, as far as the playback rules look at it.
public struct DisplayConditions: Codable, Equatable, Sendable {
    /// Another application is in front and has a window on this display («Другое приложение
    /// выбрано»). Finder, the Dock, the login window and the program's own window do not count.
    public var focused: Bool
    /// The wallpaper's window is covered, or on another Space.
    public var covered: Bool
    /// A window of another application fills the whole display.
    public var fullscreen: Bool
    /// Another process plays sound (only read while the rule `whenOtherAudio` is not `run`).
    public var otherAudio: Bool
    /// The display sleeps.
    public var displayAsleep: Bool

    public init(focused: Bool = false, covered: Bool = false, fullscreen: Bool = false, otherAudio: Bool = false,
                displayAsleep: Bool = false) {
        self.focused = focused
        self.covered = covered
        self.fullscreen = fullscreen
        self.otherAudio = otherAudio
        self.displayAsleep = displayAsleep
    }
}

/// What the rules make of the conditions of one display.
public struct RuleOutcome: Equatable, Sendable {
    /// The pause reasons the rules give: of `app-focused`, `occluded`, `fullscreen`,
    /// `other-audio`, `display-asleep`, `battery`, `low-power`, those whose rule holds the
    /// wallpaper (`pause` or `stop`) while its condition is true.
    public var holds: Set<PauseReason>
    /// The names of the rules that silence the wallpaper now (action `mute`), in the order of
    /// `AgentRules.names`. Empty: no rule mutes.
    public var mutedBy: [String]
    /// The names of the rules that stop the wallpaper now (action `stop`, and the window
    /// application is not open). Empty: no rule stops.
    public var stoppedBy: [String]
    /// The names of rules whose `stop` is held back as a `pause` because the window application
    /// is open.
    public var stopHeldBack: [String]
    /// 1.1.0 (contract rule 3): the names of the rules with the action `pause-picture` whose
    /// condition holds while the wallpaper plays sound: its picture is held and its sound plays
    /// on, so they give no reason in `holds`. (While it plays no sound such a rule holds it like
    /// `pause` and is not named here.)
    public var pictureHeldBy: [String]

    public init(holds: Set<PauseReason> = [], mutedBy: [String] = [], stoppedBy: [String] = [], stopHeldBack: [String] = [],
                pictureHeldBy: [String] = []) {
        self.holds = holds
        self.mutedBy = mutedBy
        self.stoppedBy = stoppedBy
        self.stopHeldBack = stopHeldBack
        self.pictureHeldBy = pictureHeldBy
    }

    /// True while only the picture is held (`pictureHeldBy`).
    public var holdsPictureOnly: Bool { !pictureHeldBy.isEmpty }

    public var mutes: Bool { !mutedBy.isEmpty }
    public var stops: Bool { !stoppedBy.isEmpty }
}

public enum PlaybackRules {
    /// The reasons a rule can give, and nothing else: what `DisplaySession` takes from an outcome.
    /// (`occluded`, `display-asleep`, `battery` and `low-power` reach the policy through the
    /// events they always had; an outcome names them so that `stop` knows its reason.)
    public static let ownReasons: Set<PauseReason> = [.appFocused, .fullscreen, .otherAudio, .appRule]

    /// What the rules do for a display. `windowAppOpen`: the window application runs, so no
    /// rule unloads a renderer («Stop is off while the window app is open»): its `stop` holds
    /// the wallpaper like `pause`.
    ///
    /// Round 3 of 1.0.0 (capability `app-rules`): `appRule` is the playback action of the
    /// application rule that holds and acts on this display. It overrides the playback lists
    /// about other applications (`whenFocused`, `whenCovered`, `whenFullscreen`,
    /// `whenOtherAudio`): they say nothing while it holds, and its own action counts under the
    /// name `appRule` with the reason `app-rule`. The rules about the Mac itself (`onBattery`,
    /// `lowPowerMode`, `whenDisplayAsleep`) stay.
    ///
    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): `audible` says that the
    /// wallpaper plays sound now (its kind has sound, its own switch is on, nothing silences it;
    /// `DisplaySession.playsSound`). A rule with the action `pause-picture` then holds only its
    /// picture (`pictureHeldBy`) and the sound plays on; without sound, or while a rule mutes it,
    /// it holds the wallpaper like `pause`.
    public static func outcome(rules: AgentRules, display: DisplayConditions, power: PowerState,
                               windowAppOpen: Bool, appRule: RuleAction? = nil, audible: Bool = false) -> RuleOutcome {
        var outcome = RuleOutcome()
        var pictureOnly: [(name: String, reason: PauseReason)] = []
        func apply(_ name: String, _ action: RuleAction, _ holds: Bool, _ reason: PauseReason) {
            guard holds else { return }
            switch action {
            case .run:
                break
            case .mute:
                outcome.mutedBy.append(name)
            case .pausePicture:
                // Decided below, once it is known whether another rule mutes the wallpaper.
                pictureOnly.append((name, reason))
            case .pause:
                outcome.holds.insert(reason)
            case .stop:
                outcome.holds.insert(reason)
                if windowAppOpen { outcome.stopHeldBack.append(name) } else { outcome.stoppedBy.append(name) }
            }
        }
        func action(_ rule: PowerRule) -> RuleAction {
            switch rule {
            case .keep: return .run
            case .pause: return .pause
            case .stop: return .stop
            }
        }
        apply("onBattery", action(rules.onBattery), power.onBattery, .battery)
        apply("lowPowerMode", action(rules.lowPowerMode), power.lowPowerMode, .lowPower)
        if let appRule {
            apply(AppRules.ruleName, appRule, true, .appRule)
        } else {
            apply("whenFocused", rules.whenFocused, display.focused, .appFocused)
            apply("whenCovered", rules.whenCovered, display.covered, .occluded)
            apply("whenFullscreen", rules.whenFullscreen, display.fullscreen, .fullscreen)
            if AgentRules.otherAudioSupported {
                apply("whenOtherAudio", rules.whenOtherAudio, display.otherAudio, .otherAudio)
            }
        }
        apply("whenDisplayAsleep", rules.whenDisplayAsleep, display.displayAsleep, .displayAsleep)
        // Sound wins: a wallpaper that plays sound keeps it and only its picture is held. One
        // that plays none (or that a rule mutes now) has nothing to keep, and is held.
        let keepsSound = audible && outcome.mutedBy.isEmpty
        for entry in pictureOnly {
            if keepsSound { outcome.pictureHeldBy.append(entry.name) } else { outcome.holds.insert(entry.reason) }
        }
        return outcome
    }

    /// True when the action of the cover rule holds a covered wallpaper as a whole (its reason
    /// `occluded` goes into the pause policy): `pause` and `stop` always, `pause-picture` only
    /// while the wallpaper plays no sound.
    public static func coverHolds(_ action: RuleAction, audible: Bool) -> Bool {
        switch action {
        case .run, .mute: return false
        case .pausePicture: return !audible
        case .pause, .stop: return true
        }
    }

    /// True when a rule needs the frontmost application or the list of windows to be read: one
    /// of `whenFocused` and `whenFullscreen` is not `run`.
    public static func readsWindows(_ rules: AgentRules) -> Bool {
        rules.whenFocused != .run || rules.whenFullscreen != .run
    }

    /// True when the rule `whenOtherAudio` needs other programs' sound to be read.
    public static func readsOtherAudio(_ rules: AgentRules) -> Bool {
        AgentRules.otherAudioSupported && rules.whenOtherAudio != .run
    }

    // MARK: Reading the screen

    /// Applications that are in front without being "another application": the desktop itself
    /// (Finder), and what the system puts in front on its own account.
    public static let desktopOwners: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
                                                    "com.apple.WindowManager", "com.apple.controlcenter",
                                                    "com.apple.notificationcenterui", "com.apple.Spotlight"]
    /// The window application of the program.
    public static let windowApplication = "local.driftglass.app"
    /// The program's applications beside the agent: their sound is not "another program's".
    public static let ownApplications = [windowApplication, "local.driftglass.audio"]

    /// A window that can cover the desktop: a normal window (level 0) that is not transparent.
    static func isNormal(_ window: ScreenWindow) -> Bool {
        window.layer == 0 && window.alpha > 0.05 && window.bounds.width >= 32 && window.bounds.height >= 32
    }

    /// «Другое приложение выбрано» for a display: `frontmost` (a bundle identifier) is another
    /// application and one of its normal windows lies on the display. `displayBounds` and the
    /// windows' bounds are in the window server's coordinates (origin top left).
    public static func focused(frontmost: String?, windows: [ScreenWindow], displayBounds: CGRect,
                               exempt: Set<String> = desktopOwners.union([windowApplication])) -> Bool {
        guard let frontmost, !frontmost.isEmpty, !exempt.contains(frontmost) else { return false }
        return windows.contains { $0.owner == frontmost && isNormal($0) && $0.bounds.intersects(displayBounds) }
    }

    /// «Другое приложение в полный экран» for a display: a normal window of another application
    /// covers the display from edge to edge, the place of the menu bar included (a window that
    /// is only zoomed leaves the menu bar free and does not count). `own` are the agent's own
    /// window numbers.
    public static func fullscreen(windows: [ScreenWindow], displayBounds: CGRect, own: Set<Int> = [],
                                  exempt: Set<String> = [windowApplication]) -> Bool {
        let slack: CGFloat = 1
        return windows.contains { window in
            guard isNormal(window), !own.contains(window.number), !exempt.contains(window.owner) else { return false }
            return window.bounds.minX <= displayBounds.minX + slack && window.bounds.minY <= displayBounds.minY + slack
                && window.bounds.maxX >= displayBounds.maxX - slack && window.bounds.maxY >= displayBounds.maxY - slack
        }
    }
}

/// A mute by rule: on at once, off 5 s after the last rule that muted stopped holding (Wallpaper
/// Engine's «automatic audio unmute delay»). Driven with readings of a clock the caller chooses,
/// so a test moves it by hand.
public struct RuleMuteLatch: Equatable, Sendable {
    /// Seconds between the end of the condition and the sound coming back.
    public static let restoreDelay: Double = 5

    /// True while the wallpaper is silenced by a rule (also during the 5 s after its end).
    public private(set) var muted = false
    /// The clock reading at which the sound comes back, while the condition has ended.
    public private(set) var releaseAt: Double?

    public init() {}

    /// Brings the latch up to `now` (seconds of a clock that only moves forward). `wanted`: a
    /// rule mutes at this moment. Returns the seconds after which the caller has to look again
    /// (the sound comes back then), or nil when nothing is pending.
    @discardableResult
    public mutating func update(wanted: Bool, now: Double) -> Double? {
        if wanted {
            muted = true
            releaseAt = nil
            return nil
        }
        guard muted else { return nil }
        let due = releaseAt ?? now + Self.restoreDelay
        if now >= due - 0.000_5 {
            muted = false
            releaseAt = nil
            return nil
        }
        releaseAt = due
        return due - now
    }

    /// Off at once (the wallpaper was replaced or removed, the rule was changed to something
    /// that does not mute and nothing is pending any more).
    public mutating func reset() {
        muted = false
        releaseAt = nil
    }
}

/// Whether other programs play sound, from Core Audio's process objects (probe 4b of step 0 (b);
/// NOTES.md, round 2). The reading itself is the agent's (`OtherAudioReader`); this is the part
/// that needs no audio system.
public enum OtherAudioProbe {
    /// What probe 4b came to on this Mac: the process objects are read without a permission and
    /// without a prompt, and they named another process while it played sound.
    public static let passed = true

    /// True when a process that plays sound is not one of the agent's own (`own`: the agent,
    /// its scene hosts, its audio helper and the WebKit helpers of its pages).
    public static func othersPlay(playing: [Int32], own: Set<Int32>) -> Bool {
        playing.contains { $0 > 0 && !own.contains($0) }
    }
}

/// `state.displays[].playback`: what the playback rules look at on a display and what they
/// make of it now.
public struct PlaybackRuleState: Codable, Equatable, Sendable {
    public var conditions: DisplayConditions
    /// The rules that silence the wallpaper now (action `mute`, their condition holds).
    public var mutedBy: [String]
    /// The rules that stop it now (action `stop`).
    public var stoppedBy: [String]
    /// The rules whose `stop` only holds the wallpaper because the window application is open.
    public var stopHeldBack: [String]
    /// True while a rule silences the wallpaper, the 5 s after its condition ended included.
    public var muted: Bool
    /// 1.1.0: the rules with the action `pause-picture` whose condition holds while the wallpaper
    /// plays sound, so that it plays on for its sound instead of being held
    /// (`RuleOutcome.pictureHeldBy`). Absent when none does, so that a reply reads as before.
    public var soundKeptBy: [String]?
    /// 1.1.0: the same rules, only while the renderer really holds the picture
    /// (`WallpaperRenderer.holdsPicture`: a scene whose host draws at most
    /// `PictureHold.sceneFrameRate` frames a second). Absent when nothing is held, also while a
    /// video or a page plays on as it is under `soundKeptBy`.
    public var pictureHeldBy: [String]?

    /// `pictureHeldBy` is filled with the rules of `soundKeptBy`; the display session clears it
    /// (`reporting(pictureHeld:)`) when its renderer does not hold the picture.
    public init(conditions: DisplayConditions, outcome: RuleOutcome, muted: Bool) {
        self.conditions = conditions
        mutedBy = outcome.mutedBy
        stoppedBy = outcome.stoppedBy
        stopHeldBack = outcome.stopHeldBack
        self.muted = muted
        soundKeptBy = outcome.pictureHeldBy.isEmpty ? nil : outcome.pictureHeldBy
        pictureHeldBy = soundKeptBy
    }

    /// The state as a display reports it: `pictureHeldBy` stays only while the picture really is
    /// held (`WallpaperRenderer.holdsPicture`).
    public func reporting(pictureHeld: Bool) -> PlaybackRuleState {
        var copy = self
        if !pictureHeld { copy.pictureHeldBy = nil }
        return copy
    }
}

/// The login session the agent runs in, as a text that differs from one login to the next (the
/// playlist mode `logon` steps once in each). The process of the login window belongs to the
/// user who is logged in and is started anew for every login; its pid and start time, with the
/// time of the boot, name the session. `DRIFTGLASS_TEST_LOGIN_SESSION` gives a test its own.
public enum LoginSession {
    public static let testVariable = "DRIFTGLASS_TEST_LOGIN_SESSION"

    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let text = environment[testVariable], !text.isEmpty { return "test:" + text }
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var name: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        let booted = sysctl(&name, 2, &boot, &size, nil, 0) == 0 ? Int(boot.tv_sec) : 0
        let capacity = Int(proc_listallpids(nil, 0))
        var pids = [pid_t](repeating: 0, count: max(capacity, 0) + 64)
        let count = Int(proc_listallpids(&pids, Int32(MemoryLayout<pid_t>.size * pids.count)))
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0,
                  info.pbi_uid == getuid() else { continue }
            let command = withUnsafeBytes(of: info.pbi_comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if command == "loginwindow" { return "boot:\(booted) loginwindow:\(pid):\(info.pbi_start_tvsec)" }
        }
        return "boot:\(booted)"
    }
}
