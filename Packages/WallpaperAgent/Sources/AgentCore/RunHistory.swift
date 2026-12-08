import Foundation

/// How the last runs of the agent ended, kept in `agent-runs.json` of the run-time directory.
///
/// It exists for one decision (docs/02-architecture.md, "Increment 3 contract"): under a launchd
/// restart rule an agent that crashes is started again at once, and if it is the saved wallpaper
/// that makes it crash, restoring it every time would loop for ever. So when the agent ended
/// abnormally twice in a row within a minute of starting, the next start does not restore.
public struct RunHistory: Codable, Equatable, Sendable {
    public struct Run: Codable, Equatable, Sendable {
        public var pid: Int32
        /// Seconds since 1970.
        public var startedAt: Double
        /// True once the run ended on request (the quit request, SIGTERM, SIGINT).
        public var endedCleanly: Bool
        /// True once the run had lasted `RestoreGuard.window` seconds.
        public var outlivedWindow: Bool
        /// True when this run did not restore because of the guard.
        public var restoreSkipped: Bool

        public init(pid: Int32, startedAt: Double, endedCleanly: Bool = false, outlivedWindow: Bool = false,
                    restoreSkipped: Bool = false) {
            self.pid = pid
            self.startedAt = startedAt
            self.endedCleanly = endedCleanly
            self.outlivedWindow = outlivedWindow
            self.restoreSkipped = restoreSkipped
        }

        /// Ended without being asked to, before it had lasted the window.
        public var endedAbnormallyEarly: Bool { !endedCleanly && !outlivedWindow }
    }

    /// Oldest first. Only the last few are kept.
    public var runs: [Run]

    public static let kept = 8

    public init(runs: [Run] = []) {
        self.runs = runs
    }

    /// Adds the run that is starting now. Every run before it is over (the agent is single
    /// instance and holds its lock), whatever its record says.
    public mutating func begin(pid: Int32, at date: Date = Date(), restoreSkipped: Bool = false) {
        runs.append(Run(pid: pid, startedAt: date.timeIntervalSince1970, restoreSkipped: restoreSkipped))
        if runs.count > Self.kept { runs.removeFirst(runs.count - Self.kept) }
    }

    /// Marks the current run (the last one, if it is this process).
    public mutating func markCurrent(pid: Int32, endedCleanly: Bool? = nil, outlivedWindow: Bool? = nil) {
        guard let last = runs.indices.last, runs[last].pid == pid else { return }
        if let endedCleanly { runs[last].endedCleanly = endedCleanly }
        if let outlivedWindow { runs[last].outlivedWindow = outlivedWindow }
    }

    // MARK: File

    /// A missing or unreadable file is an empty history: the guard must never keep an agent from
    /// starting.
    public static func load(from url: URL) -> RunHistory {
        guard let data = try? Data(contentsOf: url),
              let history = try? JSONDecoder().decode(RunHistory.self, from: data) else { return RunHistory() }
        return history
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public enum RestoreGuard {
    /// A run that ends abnormally sooner than this after its start counts.
    public static let window: TimeInterval = 60
    /// This many such runs in a row keep the next start from restoring.
    public static let limit = 2

    /// The reason not to restore the saved wallpaper at this start, or nil. `history` holds the
    /// runs before the one that is starting.
    public static func reasonToSkip(_ history: RunHistory) -> String? {
        let last = history.runs.suffix(limit)
        guard last.count == limit, last.allSatisfy(\.endedAbnormallyEarly) else { return nil }
        return "the agent ended abnormally \(limit) times in a row within \(Int(window)) s of starting, "
            + "so the saved wallpaper was not restored this time; set a wallpaper to show one again"
    }
}
