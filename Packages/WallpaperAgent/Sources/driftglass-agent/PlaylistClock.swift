import AgentCore
import Foundation

/// The clock the playlists read: the system's, or (test hook `DRIFTGLASS_TEST_CLOCK=manual`) one
/// that only moves when a test says so, so that a test of an hour-long timer takes a moment.
@MainActor
final class PlaylistClock {
    static let testVariable = "DRIFTGLASS_TEST_CLOCK"

    let isManual: Bool
    private var manualReading: PlaylistClockReading
    private var manualZone: TimeZone?

    init(manual: Bool) {
        isManual = manual
        manualReading = PlaylistClockReading.now()
    }

    func now() -> PlaylistClockReading {
        isManual ? manualReading : PlaylistClockReading.now()
    }

    /// The time zone daily times are read in (the system's, which follows a change of it).
    var timeZone: TimeZone {
        manualZone ?? TimeZone.autoupdatingCurrent
    }

    // MARK: Test hook

    /// Time passes: both clocks move (as during sleep, too).
    func advance(_ seconds: Double) {
        manualReading = manualReading.advanced(by: seconds)
    }

    /// The wall clock is set to another time; the monotonic clock does not move.
    func shiftWall(_ seconds: Double) {
        manualReading.wall += seconds
    }

    func setTimeZone(_ zone: TimeZone?) {
        manualZone = zone
    }
}

/// A playlist that plays on one display, with the timer that wakes it.
@MainActor
final class PlaylistPlayer {
    var runner: PlaylistRunner
    /// Wakes the player when a change falls due while the wallpaper is seen.
    var timer: Timer?
    /// True while a change is being made.
    var changing = false
    /// True while a change that fell due waits in the chain of requests (so that two reasons to
    /// look, a wake and the wallpaper being seen again, make one change).
    var changeQueued = false
    /// Whether the wallpaper could be seen at the last observation.
    var seen = false
    /// Items that showed and were then lost one after another (the display gave up on them)
    /// since the owner or the schedule last changed the playlist; at `count` the playlist stops
    /// skipping and waits for its next change, as after a round in which nothing showed.
    var lostInARow = 0
    /// When the item that shows began to show (monotonic seconds of the playlist clock).
    var shownSince: Double?
    /// The loops the display's video had played when the item began to show (`changeOnVideoEnd`).
    var loopsWhenShown = 0

    init(runner: PlaylistRunner) {
        self.runner = runner
    }

    func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }
}
