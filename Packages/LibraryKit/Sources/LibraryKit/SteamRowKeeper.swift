import Darwin
import Foundation

// The keeper of the Steam row (1.1.1, "Increment 13 contract", rules 1, 2, 3 and 5):
// `driftglass-steamrow watch`. Everything that decides is `SteamRowKeeper`, a value driven by an
// injected clock; the program's run loop (Sources/driftglass-steamrow/WatchLoop.swift) only calls
// `tick()` and sleeps for what it returns. It writes into the Steam folder only through
// `SteamRowGate.patch()`, which holds the lock of rule 2.

// MARK: The settings

/// `<support>/steamrow-settings.json`: `{"keep": bool, "onReset": "ask|restart|nothing"}`. The
/// window writes it; the keeper reads it at each event; `tools/app-install.sh` reads it too.
public struct SteamRowSettings: Sendable, Equatable, Codable {
    /// «Когда Steam убирает кнопку «ЗАПУСТИТЬ»».
    public enum OnReset: String, Sendable, Codable, CaseIterable {
        /// «Спросить» (the default): the window shows a small panel.
        case ask
        /// «Перезапускать Steam сразу».
        case restart
        /// «Ничего не делать»: the keeper does not start the window.
        case nothing
    }

    public static let fileName = "steamrow-settings.json"
    /// Larger files are not read (defaults).
    public static let maximumBytes = 64 * 1024

    /// «Возвращать кнопку «ЗАПУСТИТЬ» в Steam». False: the keeper logs why and ends with status 0.
    public var keep: Bool
    public var onReset: OnReset

    public init(keep: Bool = true, onReset: OnReset = .ask) {
        self.keep = keep
        self.onReset = onReset
    }

    public static func file(in supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent(fileName)
    }

    private enum CodingKeys: String, CodingKey { case keep, onReset }

    /// Each member on its own: a member that is absent or of another type (or an `onReset` that
    /// is none of the three words) takes its default, `true` and `ask`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keep = ((try? container.decodeIfPresent(Bool.self, forKey: .keep)) ?? nil) ?? true
        let word = ((try? container.decodeIfPresent(String.self, forKey: .onReset)) ?? nil) ?? ""
        onReset = OnReset(rawValue: word) ?? .ask
    }

    /// The settings in these bytes; the defaults when they are not a JSON object.
    public static func decode(_ data: Data) -> SteamRowSettings {
        (try? JSONDecoder().decode(SteamRowSettings.self, from: data)) ?? SteamRowSettings()
    }

    /// The settings of a support folder: the defaults when the file is absent, unreadable, larger
    /// than 64 KiB, a link, or not a JSON object.
    public static func read(supportDirectory: URL) -> SteamRowSettings {
        let path = file(in: supportDirectory).path
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return SteamRowSettings() }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= maximumBytes else { return SteamRowSettings() }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
        guard count == Int(info.st_size) else { return SteamRowSettings() }
        return decode(data)
    }

    /// One line, sorted keys: `{"keep":true,"onReset":"ask"}`.
    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"keep\":true,\"onReset\":\"ask\"}"
    }

    /// Writes the file (temporary file and rename), creating the support folder when missing.
    /// For the window: the keeper only reads.
    public func write(supportDirectory: URL) throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try Data((json + "\n").utf8).write(to: SteamRowSettings.file(in: supportDirectory), options: .atomic)
    }
}

// MARK: The log

/// `<support>/steamrow.log`: one line per event (`2026-12-09T12:18:15Z <event>`), at most 1 MB
/// (1,000,000 bytes); when a line would take it over, the file becomes `steamrow.log.1` (the older
/// one it replaces is gone) and a new file starts. Control characters of an event become spaces
/// and a line is cut at 1000 characters. The keeper logs process ids, change numbers and the
/// helper's results; never the account or anything of Steam's token files, which it does not read.
public final class SteamRowLog: @unchecked Sendable {
    public static let fileName = "steamrow.log"
    public static let olderFileName = "steamrow.log.1"
    public static let maximumBytes = 1_000_000
    public static let maximumLineCharacters = 1000

    public let file: URL
    public let olderFile: URL
    private let maximumBytes: Int
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    public init(supportDirectory: URL, maximumBytes: Int = SteamRowLog.maximumBytes, now: @escaping @Sendable () -> Date = { Date() }) {
        file = supportDirectory.appendingPathComponent(SteamRowLog.fileName)
        olderFile = supportDirectory.appendingPathComponent(SteamRowLog.olderFileName)
        self.maximumBytes = maximumBytes
        self.now = now
    }

    static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// The line as written, without its line break.
    static func line(_ event: String, at date: Date) -> String {
        var text = String(event.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F ? " " : Character($0) })
        if text.count > maximumLineCharacters { text = String(text.prefix(maximumLineCharacters - 1)) + "…" }
        return stamp(date) + " " + text
    }

    /// Appends one line. A log that cannot be written is not an error of the keeper.
    public func write(_ event: String) {
        lock.lock()
        defer { lock.unlock() }
        let data = Data((SteamRowLog.line(event, at: now()) + "\n").utf8)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var info = stat()
        if lstat(file.path, &info) == 0, Int(info.st_size) + data.count > maximumBytes {
            _ = rename(file.path, olderFile.path)
        }
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }
}

// MARK: Telling the window

/// Starts the window application for a reset row: `/usr/bin/open -n -a <bundle> --args
/// --steam-row-reset` (1.1.1, rule 3), so that the process outlives the keeper; a new process that
/// finds a running instance hands the event over and ends. Waits at most 10 s for `open`.
public struct SteamRowWindowOpener: Sendable {
    public static let resetArgument = "--steam-row-reset"
    public static let defaultTool = "/usr/bin/open"

    /// `/usr/bin/open`; a recording stand-in in tests (`DRIFTGLASS_STEAMROW_TEST_OPEN`).
    public var tool: String
    public var bundle: URL
    public var timeout: TimeInterval = 10

    public init(tool: String = SteamRowWindowOpener.defaultTool, bundle: URL) {
        self.tool = tool
        self.bundle = bundle
    }

    /// `-n -a <bundle> --args --steam-row-reset`.
    public var arguments: [String] { ["-n", "-a", bundle.path, "--args", SteamRowWindowOpener.resetArgument] }

    /// Nil when `open` ended with status 0; otherwise why not, in one line.
    public func open() -> String? { run(arguments) }

    /// The tool with other arguments (the attach: `-g steam://rungameid/431960`).
    public func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return "\(tool) could not be started: \(error.localizedDescription)"
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while process.isRunning, ProcessInfo.processInfo.systemUptime < deadline { usleep(20_000) }
        guard !process.isRunning else { return "\(tool) did not end within \(Int(timeout)) s" }
        // What it said on standard error, without waiting for an end of file that a child of
        // the tool holding the pipe would keep away.
        let descriptor = errors.fileHandleForReading.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var buffer = [UInt8](repeating: 0, count: 400)
        let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
        let said = String(decoding: buffer.prefix(max(0, count)), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        try? errors.fileHandleForReading.close()
        guard process.terminationStatus == 0 else {
            return "\(tool) ended with status \(process.terminationStatus)" + (said.isEmpty ? "" : ": " + said)
        }
        return nil
    }
}

// MARK: Steam's own update of Wallpaper Engine

/// What the client's content log says about Steam updating the row's application (1.1.1
/// touch-up, 2026-12-11). A new build of Wallpaper Engine brings a new record of it, which takes
/// the patch away; the keeper then waits until Steam has finished the update before it asks for a
/// restart, so that the question never comes in the middle of the download.
public enum SteamRowUpdateState: Sendable, Equatable {
    /// No update: the log's last state line of the application names none (or there is none).
    case idle
    /// «Update Required» without «Update Queued» or «Update Running»: the scheduler may start it in
    /// a moment, or keep it for later.
    case required
    /// «Update Queued», «Update Running» or «Update Started»: Steam works on it now.
    case active
    /// The log could not be read; why, in one line.
    case unknown(String)

    public static let activeMarks = ["Update Queued", "Update Running", "Update Started"]
    public static let requiredMark = "Update Required"

    /// The state for the text after « state changed : » of the application's last line.
    public static func of(state: String?) -> SteamRowUpdateState {
        guard let state else { return .idle }
        if activeMarks.contains(where: state.contains) { return .active }
        if state.contains(requiredMark) { return .required }
        return .idle
    }

    /// What the content log of a Steam root says about the row's application now.
    public static func read(steamRoot: URL) -> SteamRowUpdateState {
        do {
            return of(state: try SteamContentLog.lastState(of: Int(SteamGate.appID) ?? 431_960, steamRoot: steamRoot))
        } catch {
            return .unknown("\(error)")
        }
    }
}

// MARK: The keeper

/// The decisions of `driftglass-steamrow watch`, driven by an injected clock.
///
/// - **Repair.** With no `steam_osx` running it patches (`--if-needed` semantics) at its start and
///   at the first look after the last client ended (looks are 2 s apart, so within 2 s). At most
///   one attempt in 10 s; a failed attempt (`failed`, `format-changed`) is tried again 60 s later
///   while the client stays closed; `steam-running` (a client started meanwhile) again after the
///   10 s; `patched`, `already` and `not-installed` end the repair until the next client run ends.
/// - **A reset while a client runs.** Every 2 s a `stat` of the application cache. It is parsed
///   (`status`) when the stamp changed, once 5 s after a client run was first seen, and once at
///   the keeper's own start. An answer that may be a file being written (`isRetryable`) is looked
///   at again 2 s later, once per stamp; after that only a change brings the next look.
/// - **Telling the window.** When the row is installed and not patched, once per client run (pid
///   and start time of the oldest `steam_osx`) and change number, unless the settings say
///   `onReset` nothing. Not while Steam updates Wallpaper Engine (1.1.1 touch-up): while the content
///   log says the update is queued or runs, the keeper looks again every 5 s and tells the window
///   when it has ended; an update that is only required waits at most 60 s for Steam to start it.
///   A client that ends meanwhile takes the question with it: the repair patches as always.
/// - **Settings** are read at each event: the start, a client started or ended, before a patch,
///   before telling the window. `keep` false ends the keeper (`.stop`), which the program ends with
///   status 0.
/// - **An unreadable process table** counts as a running client of unknown identity: nothing is
///   patched, no run starts or ends.
public struct SteamRowKeeper {
    public struct Timings: Sendable, Equatable {
        /// The process list (and, while a client runs, the `stat`) every 2 s.
        public var poll: TimeInterval = 2
        /// At most one patch attempt in 10 s.
        public var attemptSpacing: TimeInterval = 10
        /// A failed attempt again after 60 s while the client stays closed.
        public var retryAfterFailure: TimeInterval = 60
        /// The look 5 s after a client run starts.
        public var lookAfterClientStart: TimeInterval = 5
        /// A file that did not parse, again 2 s later.
        public var lookAgain: TimeInterval = 2
        /// While Steam updates Wallpaper Engine, the content log is looked at every 5 s.
        public var updateRecheck: TimeInterval = 5
        /// An update that is only required is waited for at most 60 s.
        public var requiredGrace: TimeInterval = 60
        /// 1.1.1 touch-up, the attach: how long after a client run starts it may come (Steam
        /// settles first), how often it is looked at, and the wait after an attempt.
        public var attachDelay: TimeInterval = 8
        public var attachCheck: TimeInterval = 10
        public var attachRetry: TimeInterval = 30

        public init() {}

        /// The contract's numbers.
        public static let contract = Timings()

        /// Every interval times `factor` (tests: `DRIFTGLASS_STEAMROW_TEST_TIME_SCALE`).
        public func scaled(by factor: Double) -> Timings {
            var timings = self
            timings.poll *= factor
            timings.attemptSpacing *= factor
            timings.retryAfterFailure *= factor
            timings.lookAfterClientStart *= factor
            timings.lookAgain *= factor
            timings.updateRecheck *= factor
            timings.requiredGrace *= factor
            timings.attachDelay *= factor
            timings.attachCheck *= factor
            timings.attachRetry *= factor
            return timings
        }
    }

    /// Everything the keeper looks at or does, injected.
    public struct Dependencies {
        /// A monotonic clock in seconds.
        public var now: () -> TimeInterval
        /// The running `steam_osx` processes; nil when the process table could not be read.
        public var clients: () -> [ProcessList.Entry]?
        /// `SteamRowGate.applicationCacheStamp()`.
        public var stamp: () -> SteamRowGate.FileStamp?
        /// `SteamRowGate.status()`.
        public var status: () -> SteamRowReport
        /// `SteamRowGate.patch()`.
        public var patch: () -> SteamRowReport
        /// `SteamRowSettings.read(supportDirectory:)`.
        public var settings: () -> SteamRowSettings
        /// Starts the window application; nil when it was told, else why not.
        public var tellWindow: () -> String?
        /// One line per event (`SteamRowLog.write`).
        public var log: (String) -> Void
        /// `SteamRowUpdateState.read(steamRoot:)`: whether Steam updates Wallpaper Engine now.
        public var updateState: () -> SteamRowUpdateState
        /// 1.1.1 touch-up, the attach (`SteamRowAttach`): the agent's process when it runs; whether
        /// Steam lists the row's application as running (nil: cannot be told); the start through
        /// Steam (nil when it was asked for, else why not); a restart of Steam by the program.
        public var agentProcess: () -> ProcessList.Entry?
        public var rowAppRunning: () -> Bool?
        public var attach: () -> String?
        public var restartUnderWay: () -> Bool
        /// Review fix: when «ЗАКРЫТЬ» last stopped the wallpapers (`SteamRowAttach.closeStoppedAt`),
        /// its removal, the start of the agent's job again (nil when it runs, else why not) and
        /// the wall clock the stop's time is read against.
        public var closeStoppedAt: () -> Date? = { nil }
        public var clearCloseStopped: () -> Void = {}
        public var restoreAgent: () -> String? = { "nothing is started again here" }
        public var wallNow: () -> Date = { Date() }

        public init(now: @escaping () -> TimeInterval, clients: @escaping () -> [ProcessList.Entry]?, stamp: @escaping () -> SteamRowGate.FileStamp?,
                    status: @escaping () -> SteamRowReport, patch: @escaping () -> SteamRowReport, settings: @escaping () -> SteamRowSettings,
                    tellWindow: @escaping () -> String?, log: @escaping (String) -> Void,
                    updateState: @escaping () -> SteamRowUpdateState = { .idle },
                    agentProcess: @escaping () -> ProcessList.Entry? = { nil },
                    rowAppRunning: @escaping () -> Bool? = { nil },
                    attach: @escaping () -> String? = { "no attach here" },
                    restartUnderWay: @escaping () -> Bool = { false }) {
            self.updateState = updateState
            self.agentProcess = agentProcess
            self.rowAppRunning = rowAppRunning
            self.attach = attach
            self.restartUnderWay = restartUnderWay
            self.now = now
            self.clients = clients
            self.stamp = stamp
            self.status = status
            self.patch = patch
            self.settings = settings
            self.tellWindow = tellWindow
            self.log = log
        }
    }

    public enum Step: Sendable, Equatable {
        /// Call `tick()` again after this many seconds (never more than `poll`).
        case wait(TimeInterval)
        /// The keeper ends (the setting `keep` is off); the reason was logged. Exit status 0.
        case stop(String)
    }

    /// The identity of a reset the window was told about.
    struct Told: Hashable {
        var client: ProcessList.Entry
        var change: Int
    }

    /// A reset found while Steam updates Wallpaper Engine: the window is told when it has ended.
    struct Pending: Equatable {
        var key: Told
        /// When the content log is looked at next.
        var nextCheck: TimeInterval
        /// When an update that is only required was first seen (nil while none is).
        var requiredSince: TimeInterval?
        /// The wait was written into the log.
        var waiting = false
    }

    /// A stamp as a marker, a missing file included.
    struct StampMark: Equatable {
        var stamp: SteamRowGate.FileStamp?
    }

    public let timings: Timings
    private var dependencies: Dependencies
    /// Allowed earliness of a wake-up against a due time (timers may fire a hair early).
    private let slack: TimeInterval

    private var begun = false
    private var startPending = false
    private var tableUnreadable = false
    /// The current client run (the oldest `steam_osx`).
    public private(set) var run: ProcessList.Entry?
    private var lastStamp: StampMark?
    private var looks: [TimeInterval] = []
    private var lookedAgainFor: StampMark?
    private var told: Set<Told> = []
    private var pending: Pending?
    /// The attach: when the current client run was first seen, whether its row is patched, the
    /// next look, the agent it was made for and how many tries it took.
    private var runSeenAt: TimeInterval = 0
    private var rowPatched = false
    private var nextAttachAt: TimeInterval = 0
    private var attachAgent: ProcessList.Entry?
    private var attachTries = 0
    /// Review fix: after three quick tries the keeper keeps trying, further apart (2, 5, 10 min,
    /// then every 15 min), instead of giving up for the client run.
    private var nextTryAt: TimeInterval = 0
    private var lastRowState: String?
    /// The repair is due (no client runs).
    public private(set) var needsPatch = false
    private var lastAttemptAt: TimeInterval?
    private var nextAttemptAt: TimeInterval = -.infinity

    public init(timings: Timings = .contract, dependencies: Dependencies) {
        self.timings = timings
        self.dependencies = dependencies
        slack = min(0.05, timings.poll / 20)
    }

    private func log(_ event: String) { dependencies.log(event) }

    /// The settings at an event; the stop when `keep` is off.
    private func keepOrStop(at event: String) -> Step? {
        let settings = dependencies.settings()
        guard settings.keep else {
            let reason = "keep is off in \(SteamRowSettings.fileName) (at \(event)): the keeper ends"
            log(reason)
            return .stop(reason)
        }
        return nil
    }

    /// One look at the world; returns when to look next.
    public mutating func tick() -> Step {
        let now = dependencies.now()
        if !begun {
            begun = true
            if let stop = keepOrStop(at: "start") { return stop }
            log("keeper started, version \(LibraryBuild.text)")
            startPending = true
        }
        guard let list = dependencies.clients() else {
            if !tableUnreadable {
                tableUnreadable = true
                log("process table unreadable: counted as a running client, nothing is written")
            }
            return .wait(timings.poll)
        }
        if tableUnreadable {
            tableUnreadable = false
            log("process table readable again")
        }
        let client = list.min { ($0.started, $0.pid) < ($1.started, $1.pid) }
        if let client {
            if let stopped = dependencies.closeStoppedAt(), dependencies.wallNow().timeIntervalSince(stopped) > SteamRowAttach.quitWindowSeconds {
                // The client outlived the stop: it was «ЗАКРЫТЬ», the wallpapers stay stopped.
                dependencies.clearCloseStopped()
            }
            return clientRuns(client, now: now)
        }
        return noClient(now: now)
    }

    /// Review fix: Steam's own exit (⌘Q, a restart of the client) ends the row as «ЗАКРЫТЬ» does,
    /// and the launcher stopped the wallpapers. A client gone within `quitWindowSeconds` of that
    /// stop was Steam quitting, not the button: the wallpapers start again.
    private func clientEndedAfterClose() {
        guard let stopped = dependencies.closeStoppedAt() else { return }
        dependencies.clearCloseStopped()
        let age = dependencies.wallNow().timeIntervalSince(stopped)
        guard age >= -5, age <= SteamRowAttach.quitWindowSeconds else { return }
        guard dependencies.agentProcess() == nil else {
            log("Steam ended \(Int(max(0, age))) s after «ЗАКРЫТЬ» stopped the wallpapers: it was Steam quitting, and the agent runs already")
            return
        }
        if let why = dependencies.restoreAgent() {
            log("Steam ended \(Int(max(0, age))) s after «ЗАКРЫТЬ» stopped the wallpapers (Steam quitting, not the button); they could not be started again: \(why)")
        } else {
            log("Steam ended \(Int(max(0, age))) s after «ЗАКРЫТЬ» stopped the wallpapers: it was Steam quitting, not the button; the wallpapers are started again")
        }
    }

    private mutating func clientRuns(_ client: ProcessList.Entry, now: TimeInterval) -> Step {
        if run != client {
            if let old = run {
                log("client ended: pid \(old.pid)")
                // Review fix: a restart of Steam quicker than one look (the new client already
                // there) is Steam's own exit as well.
                clientEndedAfterClose()
            }
            run = client
            told = []
            pending = nil
            needsPatch = false
            runSeenAt = now
            rowPatched = false
            nextAttachAt = now + timings.attachDelay
            attachTries = 0
            nextTryAt = 0
            log("client started: pid \(client.pid)")
            if let stop = keepOrStop(at: "client started") { return stop }
            looks.append(now + timings.lookAfterClientStart)
            lastStamp = StampMark(stamp: dependencies.stamp())
            lookedAgainFor = nil
        } else {
            let stamp = StampMark(stamp: dependencies.stamp())
            if stamp != lastStamp {
                lastStamp = stamp
                lookedAgainFor = nil
                looks.append(now)
            }
        }
        if startPending {
            startPending = false
            looks.append(now)
        }
        if looks.contains(where: { $0 <= now + slack }) {
            looks.removeAll { $0 <= now + slack }
            if let stop = look(now: now) { return stop }
        }
        if let waiting = pending, waiting.nextCheck <= now + slack {
            if let stop = checkPending(now: now) { return stop }
        }
        if rowPatched, pending == nil, now + slack >= nextAttachAt { considerAttach(now: now) }
        let due = looks + (pending.map { [$0.nextCheck] } ?? []) + (rowPatched && pending == nil ? [nextAttachAt] : [])
        let next = due.min().map { max(0, $0 - now) } ?? timings.poll
        return .wait(min(timings.poll, next))
    }

    private mutating func noClient(now: TimeInterval) -> Step {
        if let old = run {
            run = nil
            looks = []
            lastStamp = nil
            lookedAgainFor = nil
            told = []
            log("client ended: pid \(old.pid)")
            clientEndedAfterClose()
            if pending != nil {
                pending = nil
                log("the question about the reset is dropped: the client ended (the repair patches)")
            }
            if let stop = keepOrStop(at: "client ended") { return stop }
            needsPatch = true
            // Due now, unless the last attempt was less than 10 s ago.
            nextAttemptAt = (lastAttemptAt ?? -.infinity) + timings.attemptSpacing
        }
        if startPending {
            startPending = false
            needsPatch = true
        }
        guard needsPatch else { return .wait(timings.poll) }
        if now + slack >= nextAttemptAt {
            if let stop = attempt(now: now) { return stop }
        }
        guard needsPatch else { return .wait(timings.poll) }
        return .wait(min(timings.poll, max(0, nextAttemptAt - now)))
    }

    private mutating func attempt(now: TimeInterval) -> Step? {
        if let stop = keepOrStop(at: "patch") { return stop }
        lastAttemptAt = now
        nextAttemptAt = now + timings.attemptSpacing
        let report = dependencies.patch()
        log("patch: " + SteamRowKeeper.describe(report))
        switch report.result {
        case .patched, .already, .ok, .unpatched, .notInstalled:
            needsPatch = false
        case .steamRunning:
            break
        case .formatChanged, .failed:
            nextAttemptAt = now + timings.retryAfterFailure
        }
        return nil
    }

    private mutating func look(now: TimeInterval) -> Step? {
        guard let run else { return nil }
        let report = dependencies.status()
        if report.isRetryable {
            if lookedAgainFor != lastStamp {
                lookedAgainFor = lastStamp
                looks.append(now + timings.lookAgain)
                log("status: " + SteamRowKeeper.describe(report) + "; looked at again in \(SteamRowKeeper.seconds(timings.lookAgain))")
            } else {
                log("status: " + SteamRowKeeper.describe(report) + "; looked at again when the file changes")
            }
            lastRowState = nil
            return nil
        }
        rowPatched = report.installed && report.patched
        let state = "installed \(report.installed), patched \(report.patched), change \(report.changeNumber.map(String.init) ?? "unknown")"
        if state != lastRowState {
            lastRowState = state
            log("row: " + state)
        }
        guard report.installed, !report.patched, let change = report.changeNumber else {
            if pending != nil {
                pending = nil
                log("the question about the reset is dropped: the row is " + (report.installed ? "patched again" : "not installed"))
            }
            return nil
        }
        let key = Told(client: run, change: change)
        guard !told.contains(key) else { return nil }
        if pending?.key == key { return nil }
        pending = Pending(key: key, nextCheck: now)
        log("reset found: change \(change), client pid \(run.pid)")
        return checkPending(now: now)
    }

    /// 1.1.1 touch-up: the wallpapers play and Steam does not list Wallpaper Engine as running: the
    /// row is started through Steam with the keeper's request (no window), so that its button says
    /// «ЗАКРЫТЬ» and stops them. Not while Steam updates it, not during the program's own restart of
    /// Steam; three tries 30 s apart for one agent in one client run, then further apart (2, 5,
    /// 10 min, then every 15 min: a client still at its sign-in starts nothing).
    private mutating func considerAttach(now: TimeInterval) {
        nextAttachAt = now + timings.attachCheck
        guard dependencies.settings().keep, let agent = dependencies.agentProcess() else {
            attachAgent = nil
            return
        }
        if agent != attachAgent {
            attachAgent = agent
            attachTries = 0
            nextTryAt = 0
        }
        guard !dependencies.restartUnderWay() else { return }
        switch dependencies.updateState() {
        case .active, .required: return
        case .idle, .unknown: break
        }
        guard let running = dependencies.rowAppRunning() else { return }
        if running {
            attachTries = 0
            nextTryAt = 0
            return
        }
        guard now + slack >= nextTryAt else { return }
        attachTries += 1
        if let why = dependencies.attach() {
            log("attach failed: \(why)")
        } else {
            log("attach: the wallpapers play (agent pid \(agent.pid)); Steam is asked to list Wallpaper Engine as running, its button says «ЗАКРЫТЬ»")
        }
        let wait = SteamRowKeeper.attachWait(afterTry: attachTries, retry: timings.attachRetry)
        if attachTries == 3 {
            log("attach: 3 tries made; Steam is asked again after 2, 5 and 10 min, then every 15 min, while the wallpapers play and it does not list them")
        }
        nextTryAt = now + wait
        nextAttachAt = min(nextTryAt, now + timings.attachCheck)
    }

    /// The wait after a try: the retry (30 s) for the first two, then 4, 10 and 20 times it, then
    /// 30 times it (2, 5, 10 and 15 min at the contract's timings).
    static func attachWait(afterTry tries: Int, retry: TimeInterval) -> TimeInterval {
        switch tries {
        case ..<3: return retry
        case 3: return retry * 4
        case 4: return retry * 10
        case 5: return retry * 20
        default: return retry * 30
        }
    }

    /// The reset that waits: told now, unless Steam updates Wallpaper Engine (then looked at again).
    private mutating func checkPending(now: TimeInterval) -> Step? {
        guard var waiting = pending else { return nil }
        let settings = dependencies.settings()
        guard settings.keep else {
            let reason = "keep is off in \(SteamRowSettings.fileName) (at reset found): the keeper ends"
            log(reason)
            return .stop(reason)
        }
        if settings.onReset != .nothing {
            switch dependencies.updateState() {
            case .active:
                if !waiting.waiting {
                    waiting.waiting = true
                    log("Steam is updating Wallpaper Engine: the window is told when the update has ended")
                }
                waiting.requiredSince = nil
                waiting.nextCheck = now + timings.updateRecheck
                pending = waiting
                return nil
            case .required:
                let since = waiting.requiredSince ?? now
                if waiting.requiredSince == nil {
                    waiting.requiredSince = now
                    log("Steam says Wallpaper Engine needs an update: the window waits up to \(SteamRowKeeper.seconds(timings.requiredGrace)) for it to start")
                }
                if now + slack < since + timings.requiredGrace {
                    waiting.waiting = true
                    waiting.nextCheck = min(now + timings.updateRecheck, since + timings.requiredGrace)
                    pending = waiting
                    return nil
                }
                log("Steam did not start the update of Wallpaper Engine within \(SteamRowKeeper.seconds(timings.requiredGrace)): the window is told")
            case .idle:
                if waiting.waiting { log("Steam's update of Wallpaper Engine has ended") }
            case .unknown(let why):
                log("whether Steam updates Wallpaper Engine cannot be told (\(why)): the window is told")
            }
        }
        pending = nil
        told.insert(waiting.key)
        let change = waiting.key.change
        if settings.onReset == .nothing {
            log("window not told: onReset is nothing")
        } else if let why = dependencies.tellWindow() {
            log("window could not be told: \(why)")
        } else {
            log("window told: change \(change), onReset \(settings.onReset.rawValue)")
        }
        return nil
    }

    static func seconds(_ value: TimeInterval) -> String {
        value == value.rounded() ? "\(Int(value)) s" : String(format: "%.2f s", value)
    }

    /// The helper's answer in one line of the log.
    static func describe(_ report: SteamRowReport) -> String {
        var text = report.result.rawValue
        if let change = report.changeNumber { text += ", change \(change)" }
        text += ", launcher \(report.launcher.rawValue)"
        if let detail = report.detail { text += " (\(detail))" }
        return text
    }
}

// MARK: `driftglass-steamrow watch`

/// The command line of `watch`, made ready for the program's run loop.
///
/// `driftglass-steamrow watch [--steam-root <path>] [--support-dir <path>] [--bundle <path>]`
///
/// - The real Steam folder only from the installed helper (`SteamRowCommand.isInstalledHelper`) or
///   with `DRIFTGLASS_STEAMROW_ALLOW_REAL=1`, exactly as `patch`; a root that is not the real one
///   needs `--support-dir` (or `DRIFTGLASS_RUNTIME_DIR`) outside the application's own folder.
/// - Refused before anything is written (exit 1): a support folder inside the Steam root given,
///   inside the account's Steam folder or inside `~/Library/LaunchAgents`; a test root inside the
///   account's Steam folder.
/// - Test variables, honoured only for a root that is not the real one:
///   `DRIFTGLASS_STEAMROW_TEST_RUNNING` (`0`, `1`, or the path of a file read at each look, see
///   `SteamRowCommand.testClients`), `DRIFTGLASS_STEAMROW_TEST_OPEN` (the program run instead of
///   `/usr/bin/open`, with the same arguments), `DRIFTGLASS_STEAMROW_TEST_TIME_SCALE` (a factor
///   above 0 and at most 1 for every interval).
/// - For a root that is not the real one and no `DRIFTGLASS_STEAMROW_TEST_OPEN`, the window is
///   never started (the log says so): `/usr/bin/open` runs only for the real row.
public enum SteamRowWatch {
    public static let testOpenVariable = "DRIFTGLASS_STEAMROW_TEST_OPEN"
    /// A test root's stand-in for the agent: while the file it names exists, the agent "runs".
    public static let testAgentVariable = "DRIFTGLASS_STEAMROW_TEST_AGENT"
    public static let testTimeScaleVariable = "DRIFTGLASS_STEAMROW_TEST_TIME_SCALE"
    /// One keeper per support folder: `<support>/steamrow-watch.lock` (exclusive `flock`, held for
    /// the keeper's life; a second keeper waits, looking every 2 s, and ends on TERM).
    public static let instanceLockName = "steamrow-watch.lock"

    /// What the run loop needs.
    public struct Prepared: Sendable {
        public var gate: SteamRowGate
        public var supportDirectory: URL
        public var timings: SteamRowKeeper.Timings
        public var opener: SteamRowWindowOpener?
        public var clients: @Sendable () -> [ProcessList.Entry]?
        public var log: SteamRowLog
        public var realRoot: Bool
        /// 1.1.1 touch-up: the agent's process (the real process list only for the real Steam
        /// folder; a test root sees a stand-in, `DRIFTGLASS_STEAMROW_TEST_AGENT`, or none).
        public var agentProcess: @Sendable () -> ProcessList.Entry? = { nil }
        /// Review fix: starts the agent's job again after Steam's own exit (only for the real root).
        public var restoreAgent: @Sendable () -> String? = { "a test Steam root starts no agent" }

        public var instanceLockFile: URL { supportDirectory.appendingPathComponent(SteamRowWatch.instanceLockName) }

        /// The keeper over these, with the monotonic clock of the process.
        public func makeKeeper(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> SteamRowKeeper {
            let gate = self.gate
            let support = supportDirectory
            let opener = self.opener
            let log = self.log
            let dependencies = SteamRowKeeper.Dependencies(
                now: now,
                clients: clients,
                stamp: { gate.applicationCacheStamp() },
                status: { gate.status() },
                patch: { gate.patch() },
                settings: { SteamRowSettings.read(supportDirectory: support) },
                tellWindow: {
                    guard let opener else {
                        return "a Steam root that is not the real one starts no window (name \(SteamRowWatch.testOpenVariable))"
                    }
                    return opener.open()
                },
                log: { log.write($0) },
                updateState: { [root = gate.configuration.steamRoot] in SteamRowUpdateState.read(steamRoot: root) },
                agentProcess: agentProcess,
                rowAppRunning: { [root = gate.configuration.steamRoot] in
                    do {
                        return try SteamContentLog.lastState(of: Int(SteamGate.appID) ?? 431_960, steamRoot: root)?.contains("App Running") ?? false
                    } catch {
                        return nil
                    }
                },
                attach: {
                    guard let opener else {
                        return "a Steam root that is not the real one is not started through Steam (name \(SteamRowWatch.testOpenVariable))"
                    }
                    do {
                        try SteamRowAttach.writeRequest(in: support)
                    } catch {
                        return "the request could not be written: \(error)"
                    }
                    return opener.run(["-g", SteamRowAttach.runAddress])
                },
                restartUnderWay: { SteamRowAttach.restartUnderWay(in: support) })
            var keeperDependencies = dependencies
            keeperDependencies.closeStoppedAt = { SteamRowAttach.closeStoppedAt(in: support) }
            keeperDependencies.clearCloseStopped = { SteamRowAttach.clearCloseStopped(in: support) }
            keeperDependencies.restoreAgent = restoreAgent
            return SteamRowKeeper(timings: timings, dependencies: keeperDependencies)
        }

        /// The first line of the log, before the keeper's own.
        public var startLine: String {
            "watch: " + (realRoot ? "the account's Steam folder" : "a test Steam folder \(gate.configuration.steamRoot.path)")
                + (timings == .contract ? "" : ", intervals scaled (poll \(SteamRowKeeper.seconds(timings.poll)))")
        }
    }

    /// The options that take a value, for finding the verb.
    static let valueOptions: Set<String> = ["--steam-root", "--support-dir", "--support", "--bundle", "--label", "--launch-agents"]

    /// The first argument that is not an option or an option's value.
    public static func verb(of arguments: [String]) -> String? {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if valueOptions.contains(argument) {
                index += 2
                continue
            }
            if !argument.hasPrefix("-") { return argument }
            index += 1
        }
        return nil
    }

    /// True for `watch`, which the program runs in its own loop.
    public static func isWatch(_ arguments: [String]) -> Bool { verb(of: arguments) == "watch" }

    public static func usage(_ detail: String) -> (exitCode: Int32, output: String) {
        let report = SteamRowReport(installed: false, patched: false, steamRunning: false, changeNumber: nil, launcher: .missing,
                                    result: .failed, detail: detail, backup: nil)
        return (report.exitCode, report.json + "\n")
    }

    /// Reads the command line; a refusal is the helper's usual failure object and exit status 1.
    public static func prepare(_ arguments: [String], environment: SteamRowCommand.Environment) -> Result<Prepared, WatchRefusal> {
        let usageText = "usage: driftglass-steamrow watch [--steam-root <path>] [--support-dir <path>] [--bundle <path>]"
        var steamRoot: String? = environment.variables[SteamRowCommand.steamRootVariable].flatMap { $0.isEmpty ? nil : $0 }
        var support: String? = environment.variables[SteamRowCommand.runtimeVariable].flatMap { $0.isEmpty ? nil : $0 }
        var bundle: String?
        var sawVerb = false
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "watch" where !sawVerb:
                sawVerb = true
            case "--json":
                continue
            case "--steam-root", "--support-dir", "--support", "--bundle":
                guard index < arguments.count else { return .failure(WatchRefusal(usage("usage: \(argument) needs a value"))) }
                let value = (arguments[index] as NSString).expandingTildeInPath
                index += 1
                if argument == "--steam-root" { steamRoot = value } else if argument == "--bundle" { bundle = value } else { support = value }
            default:
                return .failure(WatchRefusal(usage("\(usageText); unknown: \(argument)")))
            }
        }
        guard sawVerb else { return .failure(WatchRefusal(usage(usageText))) }

        let root = steamRoot.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? environment.realSteamRoot
        let bundleURL = bundle.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? SteamRowCommand.enclosingBundle(ofHelper: environment.executablePath) ?? URL(fileURLWithPath: "/Applications/Driftglass.app", isDirectory: true)
        guard bundleURL.path.hasPrefix("/"), !bundleURL.path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return .failure(WatchRefusal(usage("the bundle path cannot be used")))
        }
        let supportURL = support.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? environment.defaultSupportDirectory
        var configuration = SteamRowGate.Configuration(steamRoot: root, supportDirectory: supportURL, bundle: bundleURL)
        configuration.realSteamRoot = environment.realSteamRoot
        configuration.allowRealRoot = environment.variables[SteamRowGate.allowRealVariable] == "1" || SteamRowCommand.isInstalledHelper(environment.executablePath)
        configuration.now = environment.now
        let real = SteamRowGate(configuration).isRealRoot
        if real, !configuration.allowRealRoot {
            return .failure(WatchRefusal(usage("interlock: the keeper of the real Steam folder runs only as the helper inside the installed application (or with \(SteamRowGate.allowRealVariable)=1)")))
        }
        if !real, PathTools.comparisonKey(PathTools.canonical(supportURL)) == PathTools.comparisonKey(PathTools.canonical(LibraryPaths.applicationSupport)) {
            return .failure(WatchRefusal(usage("name --support-dir (or \(SteamRowCommand.runtimeVariable)) for a Steam root that is not the real one: its log, lock and backups do not belong into the application's own folder")))
        }
        // The keeper writes its log, its instance lock and (through the gate) its backups in the
        // support folder: never inside a Steam folder (the one given or the account's), never in
        // the folder of login items. Refused before anything is written.
        if !real, SteamRowGate.isInsideAny(root, [environment.realSteamRoot, SteamGate.defaultSteamRoot]) {
            return .failure(WatchRefusal(usage("a test Steam root inside the account's Steam folder is not watched")))
        }
        if SteamRowGate.isInsideAny(supportURL, [root, environment.realSteamRoot, SteamGate.defaultSteamRoot]) {
            return .failure(WatchRefusal(usage("the support folder lies inside the Steam folder; the keeper writes nothing there")))
        }
        if SteamRowGate.isInsideAny(supportURL, [SteamRowService.defaultLaunchAgents, environment.launchAgentsDirectory]) {
            return .failure(WatchRefusal(usage("the support folder lies inside ~/Library/LaunchAgents; the keeper writes nothing there")))
        }

        var timings = SteamRowKeeper.Timings.contract
        var clients: @Sendable () -> [ProcessList.Entry]? = { ProcessList.processes(named: ProcessList.steamClientName) }
        var opener: SteamRowWindowOpener? = real ? SteamRowWindowOpener(bundle: bundleURL) : nil
        if let running = environment.steamIsRunning {
            clients = { running() ? [ProcessList.Entry(pid: 1, started: 0)] : [] }
        }
        if !real {
            if let text = environment.variables[SteamRowCommand.testRunningVariable], let stand = SteamRowCommand.testClients(text) {
                clients = stand
            }
            if let tool = environment.variables[testOpenVariable], !tool.isEmpty {
                guard tool.hasPrefix("/") else { return .failure(WatchRefusal(usage("\(testOpenVariable) must be an absolute path"))) }
                opener = SteamRowWindowOpener(tool: tool, bundle: bundleURL)
            }
            if let text = environment.variables[testTimeScaleVariable], !text.isEmpty {
                guard let factor = Double(text), factor > 0, factor <= 1 else {
                    return .failure(WatchRefusal(usage("\(testTimeScaleVariable) must be a number above 0 and at most 1")))
                }
                timings = timings.scaled(by: factor)
            }
        }
        // The gate decides "a client runs" from the same source as the keeper.
        let source = clients
        configuration.steamIsRunning = { source().map { !$0.isEmpty } ?? true }
        let log = SteamRowLog(supportDirectory: supportURL)
        var prepared = Prepared(gate: SteamRowGate(configuration), supportDirectory: supportURL, timings: timings, opener: opener,
                                clients: clients, log: log, realRoot: real)
        if real {
            // Review fix: the installed bundle's agent of this account only (a self-test agent
            // from a build folder has the same name).
            let agentPath = bundleURL.appendingPathComponent("Contents/Helpers/" + SteamRowAttach.agentProcessName).resolvingSymlinksInPath().path
            prepared.agentProcess = {
                ProcessList.processes(named: SteamRowAttach.agentProcessName)?
                    .filter { ProcessList.isOwn($0.pid, executable: agentPath) }
                    .min { ($0.started, $0.pid) < ($1.started, $1.pid) }
            }
            let launchAgents = environment.launchAgentsDirectory
            prepared.restoreAgent = { SteamRowAttach.restoreAgentJob(support: supportURL, launchAgents: launchAgents) }
        } else if let path = environment.variables[testAgentVariable], path.hasPrefix("/") {
            prepared.agentProcess = { FileManager.default.fileExists(atPath: path) ? ProcessList.Entry(pid: 2, started: 0) : nil }
        }
        return .success(prepared)
    }

    /// A refusal of `watch`: what to print and the exit status.
    public struct WatchRefusal: Error, Sendable {
        public var exitCode: Int32
        public var output: String

        init(_ pair: (exitCode: Int32, output: String)) {
            exitCode = pair.exitCode
            output = pair.output
        }
    }

    /// The instance lock of a support folder: the descriptor while it is held, nil while another
    /// keeper holds it (or it cannot be opened). Closing the descriptor (or ending) releases it.
    public static func tryInstanceLock(_ file: URL) -> Int32? {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            if errno == EINTR { continue }
            close(descriptor)
            return nil
        }
        return descriptor
    }
}
