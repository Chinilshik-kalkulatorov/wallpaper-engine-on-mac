import Foundation

/// Decides what a display session does with its player: the pause policy plus the life cycle of
/// the player it applies to. A pure state machine, so the interleavings of events with a wallpaper
/// that is still starting can be tested without a screen.
///
/// The rule it enforces: a command reaches the player only while the player is `ready`. Events that
/// arrive while a wallpaper is starting change the policy but not the player; when the start ends,
/// the player is driven from the final policy state in both directions (play or pause).
public struct PlaybackDirector: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// No wallpaper (none set, stopped, or the start failed).
        case idle
        /// A player is being created and made ready. It must not be played yet.
        case starting
        /// The player is shown and follows the policy.
        case ready
    }

    /// What a `set` request knew about the display when it arrived. A request can take a long time
    /// (a remux), and `stop` and `pause` are carried out at once, so the request compares this with
    /// the display's state when it finally gets to it.
    public struct SetTicket: Equatable, Sendable {
        let pauseSerial: Int
        let stopSerial: Int
        /// True for a `set` typed by the owner: it is a wish to see the wallpaper and ends an
        /// earlier pause request. False for a restore at start.
        let clearsUserPause: Bool
    }

    public private(set) var policy: PausePolicy
    public private(set) var phase: Phase = .idle
    /// Number of pause requests so far.
    public private(set) var pauseSerial = 0
    /// Number of stop requests so far.
    public private(set) var stopSerial = 0

    public init(reasons: Set<PauseReason> = []) {
        policy = PausePolicy(reasons: reasons)
    }

    /// Feeds an event into the policy. Returns the command to carry out on the player, which is
    /// only ever the case while the player is ready.
    public mutating func handle(_ event: PolicyEvent) -> PlaybackCommand? {
        if event == .userPause || event == .userStop { pauseSerial += 1 }
        let command = policy.handle(event)
        return phase == .ready ? command : nil
    }

    /// Taken when a `set` request (or a restore) arrives.
    public func ticket(userRequest: Bool) -> SetTicket {
        SetTicket(pauseSerial: pauseSerial, stopSerial: stopSerial, clearsUserPause: userRequest)
    }

    /// False when a `stop` arrived after the request the ticket belongs to: the request must then
    /// leave this display alone.
    public func admits(_ ticket: SetTicket) -> Bool {
        ticket.stopSerial == stopSerial
    }

    /// The old player is gone and a new one is being created.
    public mutating func beginStart() {
        phase = .starting
    }

    /// The new player is ready and the wallpaper is shown. Returns what to do with the player; it
    /// is always a command, taken from the state the policy is in now.
    ///
    /// An earlier pause request ends here only for an owner's `set` (see `SetTicket`), and only if
    /// no `pause` arrived after that `set`. A rebuild by the watchdog passes no ticket.
    public mutating func finishStart(occluded: Bool, ticket: SetTicket?) -> PlaybackCommand {
        if let ticket, ticket.clearsUserPause, ticket.pauseSerial == pauseSerial {
            // Also what `stop-playback` asked for: setting a wallpaper is a wish to see it.
            policy.handle(.userPlay)
        }
        policy.handle(.occlusionChanged(occluded: occluded))
        phase = .ready
        return policy.shouldPlay ? .play : .pause
    }

    /// The start failed; there is no player.
    public mutating func abandonStart() {
        phase = .idle
    }

    /// The start of a new player failed while the old one was kept showing (a fade that could not
    /// begin): the old player is the one the policy drives again. The caller brings it into the
    /// state the policy is in now, because events during the start reached no player.
    public mutating func cancelStart() {
        if phase == .starting { phase = .ready }
    }

    /// A stop request (or the end of the session): there is no player any more.
    public mutating func stop() {
        stopSerial += 1
        phase = .idle
    }

    /// Watchdog: what to do when the player does not do what the policy says. Nil when they agree.
    public func correction(isAdvancing: Bool) -> PlaybackCommand? {
        guard phase == .ready, policy.shouldPlay != isAdvancing else { return nil }
        return policy.shouldPlay ? .play : .pause
    }
}
