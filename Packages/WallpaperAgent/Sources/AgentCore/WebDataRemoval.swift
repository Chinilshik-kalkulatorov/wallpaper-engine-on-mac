import Darwin
import Foundation

/// What `driftglass-agent --remove-web-data` ends with and what it says (increment 9).
///
/// Status 0 means one thing only: every web data store the run-time directory's index lists was
/// removed (also when it lists none). Everything else is non-zero and says so on standard error:
/// another agent holds the lock of the run-time directory (nothing was tried), a store was not
/// removed or the index could not be read, or SIGTERM or SIGINT arrived before the end.
///
/// Standard output carries the lines the window app reads; the last one is the summary
/// "N of M web data store(s) removed", printed only when the removal ran to its end.
public enum WebDataRemoval {
    public static let argument = "--remove-web-data"

    /// Every store the index lists was removed.
    public static let removedStatus: Int32 = 0
    /// A store was not removed, or the index could not be read.
    public static let incompleteStatus: Int32 = 1
    /// Another agent holds the lock of the run-time directory: nothing was removed
    /// (`EX_TEMPFAIL`: try again once that agent has ended).
    public static let lockHeldStatus: Int32 = 75
    /// SIGTERM or SIGINT before the end: 128 plus the signal, as a shell reports it (143, 130).
    public static func interruptedStatus(_ signal: Int32) -> Int32 { 128 + signal }

    /// Whether these arguments (the program's own first) ask for the maintenance run. Read before
    /// the options are parsed, for the signal handlers of the very first statement. Any other
    /// place where the text could stand (the value of `--runtime-dir` or `--level`) is a usage
    /// error anyway.
    public static func isRequested(arguments: [String]) -> Bool {
        arguments.dropFirst().contains(argument)
    }

    /// Standard error when another agent holds the lock.
    public static func lockHeldLine(holder: Int32?) -> String {
        let pid = holder.map { " (pid \($0))" } ?? ""
        return "driftglass-agent: another agent is using this run-time directory\(pid): no web data store was removed; end that agent first"
    }

    /// Standard output, before the first store is tried.
    public static func startLine(recorded: Int) -> String {
        "removing \(recorded) recorded web data store(s)"
    }

    /// Standard output, the last line of a removal that ran to its end. The window app reads it
    /// ("Uninstaller.removerSummary"), so its shape stays.
    public static func summaryLine(removed: Int, recorded: Int) -> String {
        "\(removed) of \(recorded) web data store(s) removed"
    }

    /// Standard error when the index exists but cannot be read: nothing is known, so nothing is
    /// removed and the run is not a success.
    public static func unreadableIndexLine(_ problem: String) -> String {
        "driftglass-agent: the index of web data stores cannot be read (\(problem)): no web data store was removed"
    }

    /// Test hook: seconds the maintenance run waits after the start line before it tries the first
    /// store, so that a test can send a signal in the middle of a run. Read only together with
    /// `DRIFTGLASS_TEST_HOOKS=1`; at most 60.
    public static let testDelayVariable = "DRIFTGLASS_TEST_REMOVE_WEB_DATA_DELAY"

    public static func testDelay(environment: [String: String]) -> TimeInterval {
        delay(testDelayVariable, environment: environment)
    }

    /// Test hook: seconds the maintenance run waits after the summary line before it exits, so
    /// that a test can send a signal after the end (it must not turn a complete removal into a
    /// failure). Read only together with `DRIFTGLASS_TEST_HOOKS=1`; at most 60.
    public static let testEndDelayVariable = "DRIFTGLASS_TEST_REMOVE_WEB_DATA_END_DELAY"

    public static func testEndDelay(environment: [String: String]) -> TimeInterval {
        delay(testEndDelayVariable, environment: environment)
    }

    private static func delay(_ variable: String, environment: [String: String]) -> TimeInterval {
        guard environment["DRIFTGLASS_TEST_HOOKS"] == "1", let text = environment[variable],
              let seconds = TimeInterval(text), seconds.isFinite, seconds > 0 else { return 0 }
        return min(seconds, 60)
    }

    /// What the removal has done over its attempts (a refused store is tried again for a while).
    ///
    /// Each key counts once: a store removed in one attempt can be reported removed again by the
    /// next one when the index could not be saved in between (WebKit no longer has the store, which
    /// counts as removed). Adding the attempts' lists up once printed "3 of 2 web data store(s)
    /// removed", which the window app refuses although the status was 0 (review of increment 9).
    public struct Tally: Sendable {
        /// The keys removed so far, each once, in the order they were first removed.
        public private(set) var removed: [String] = []
        private var seen: Set<String> = []

        public init() {}

        /// Adds one attempt's removed keys; returns the ones not seen before, in their order.
        @discardableResult
        public mutating func add(_ keys: [String]) -> [String] {
            var new: [String] = []
            for key in keys where seen.insert(key).inserted {
                removed.append(key)
                new.append(key)
            }
            return new
        }

        /// How many of the recorded stores were removed: never more than were recorded.
        public func removedCount(of recorded: Set<String>) -> Int {
            recorded.intersection(seen).count
        }

        /// Complete: nothing failed in the last attempt and every recorded store was removed.
        public func isComplete(recorded: Set<String>, lastFailures: Int) -> Bool {
            lastFailures == 0 && recorded.isSubset(of: seen)
        }
    }
}

/// The handlers of the maintenance run (see `EarlySignals.endRemovalAsInterrupted`). Plain global
/// functions for the reason `exitWithStatusZero` gives; the messages are string literals, so the
/// handler writes them with `write(2)` without allocating, and `_exit` is safe in a handler.
private func endInterruptedRemoval(_ signal: Int32) {
    let message: StaticString = signal == SIGINT
        ? "driftglass-agent: --remove-web-data was stopped by SIGINT before the end: not every web data store was removed\n"
        : "driftglass-agent: --remove-web-data was stopped by SIGTERM before the end: not every web data store was removed\n"
    _ = Darwin.write(2, message.utf8Start, message.utf8CodeUnitCount)
    _exit(128 + signal)
}

/// The handlers once the removal has reached its end: the status is known, nothing is left to
/// stop, so a signal ends the process with that status and says nothing (one plain function per
/// status, so that a handler reads no variable; `WebDataRemovalTests` checks the literals).
private func endFinishedRemovalComplete(_ signal: Int32) {
    _exit(0)  // WebDataRemoval.removedStatus, as a literal: a handler touches no static
}

private func endFinishedRemovalIncomplete(_ signal: Int32) {
    _exit(1)  // WebDataRemoval.incompleteStatus
}

extension EarlySignals {
    /// For the maintenance run, in place of `endWithStatusZero`: SIGTERM and SIGINT end the
    /// process at once with a line on standard error and status 128 plus the signal, because a
    /// removal that did not reach its end is not a success.
    public static func endRemovalAsInterrupted() {
        signal(SIGTERM, endInterruptedRemoval)
        signal(SIGINT, endInterruptedRemoval)
    }

    /// For the maintenance run once it has reached its end, before the summary line: a SIGTERM or
    /// SIGINT from then on ends the process with the run's real status (0 or 1), not with the
    /// line that it was stopped before the end and 143 or 130 (review of increment 9).
    public static func endRemovalWith(status: Int32) {
        let handler: @convention(c) (Int32) -> Void = status == WebDataRemoval.removedStatus
            ? endFinishedRemovalComplete : endFinishedRemovalIncomplete
        signal(SIGTERM, handler)
        signal(SIGINT, handler)
    }
}
