import CoreAudio
import Foundation
@testable import AudioCapture
@testable import AudioCore

/// A clock whose time moves only when a test says so; due work runs in order of its time.
@MainActor
final class ManualClock: CaptureClock {
    final class Item: CaptureTimer {
        let due: TimeInterval
        let order: Int
        let work: @MainActor () -> Void
        var cancelled = false
        init(due: TimeInterval, order: Int, work: @escaping @MainActor () -> Void) {
            self.due = due
            self.order = order
            self.work = work
        }
        func cancel() { cancelled = true }
    }

    private(set) var now: TimeInterval = 1000
    private var items: [Item] = []
    private var counter = 0

    func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any CaptureTimer {
        counter += 1
        let item = Item(due: now + max(0, seconds), order: counter, work: work)
        items.append(item)
        return item
    }

    /// Moves time forward, running everything that falls due on the way.
    func advance(_ seconds: TimeInterval) {
        let end = now + seconds
        while true {
            items.removeAll { $0.cancelled }
            guard let next = items.filter({ $0.due <= end }).min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) else { break }
            items.removeAll { $0 === next }
            now = max(now, next.due)
            next.work()
        }
        now = end
    }

    var pending: Int { items.filter { !$0.cancelled }.count }
}

/// A Core Audio stand-in: what was opened and closed, failures on demand, a callback counter a
/// test moves by hand.
@MainActor
final class FakeTapBackend: TapBackend {
    final class Session: TapSession {
        let format: PCMFormat
        var callbacks: UInt64 = 0
        var heardSound: Bool
        let number: Int
        init(format: PCMFormat, number: Int, heardSound: Bool) {
            self.format = format
            self.number = number
            self.heardSound = heardSound
        }
    }

    var opens = 0
    /// Whether new sessions have delivered sound already (true unless a test is about silence).
    var sessionsHearSound = true
    var closes = 0
    var excluded: [[Int32]] = []
    /// Errors the next opens throw, in order (nil: succeed).
    var openFailures: [TapError?] = []
    var closeFailure: TapError?
    var outputRunning = true
    var watching = false
    private var changed: (@MainActor () -> Void)?
    private(set) var sessions: [Session] = []
    var format = PCMFormat(sampleRate: 48_000, sourceChannels: 2)

    func open(sink: any PCMSink, excluding pids: [Int32]) throws -> any TapSession {
        opens += 1
        excluded.append(pids)
        if !openFailures.isEmpty, let failure = openFailures.removeFirst() { throw failure }
        let session = Session(format: format, number: opens, heardSound: sessionsHearSound)
        sessions.append(session)
        return session
    }

    func close(_ session: any TapSession) throws {
        closes += 1
        if let closeFailure { throw closeFailure }
    }

    func outputDeviceIsRunning() -> Bool { outputRunning }

    func watchOutputDevice(_ changed: @escaping @MainActor () -> Void) {
        watching = true
        self.changed = changed
    }

    func unwatchOutputDevice() {
        watching = false
        changed = nil
    }

    /// The system says the default output device changed.
    func deviceChanged() { changed?() }

    /// The newest session's I/O procedure is called `count` more times.
    func call(_ count: UInt64 = 1) { sessions.last?.callbacks += count }
}

/// A sink that keeps everything.
final class CollectingSink: PCMSink, @unchecked Sendable {
    var formats: [PCMFormat] = []
    var frames: [Float] = []
    var ends = 0
    func begin(_ format: PCMFormat) { formats.append(format) }
    func write(_ pointer: UnsafePointer<Float>, count: Int) { frames.append(contentsOf: UnsafeBufferPointer(start: pointer, count: count * 2)) }
    func end() { ends += 1 }
}

/// The helper's side of the link, in memory.
final class MemoryHelperLink: HelperSideLink, AgentSideLink {
    var control: HelperControl?
    var reports: [HelperReport] = []
    var permissionReports: [HelperReport] = []
    var controlWrites = 0
    var mode: HelperMode = .capture

    func readControl() -> HelperControl? { control }
    func publish(_ report: HelperReport) {
        if report.mode == .capture { reports.append(report) } else { permissionReports.append(report) }
    }
    func writeControl(_ control: HelperControl) throws {
        controlWrites += 1
        self.control = control
    }
    func readReport() -> HelperReport? { reports.last }
    func readPermissionReport() -> HelperReport? { permissionReports.last }
    func removePermissionReport() { permissionReports = [] }
}

/// Processes a test says are alive, and their ends.
@MainActor
final class FakeProcesses: ProcessWatcher {
    var alive: Set<Int32> = []
    private var watchers: [Int32: [@MainActor () -> Void]] = [:]
    func isAlive(_ pid: Int32) -> Bool { alive.contains(pid) }
    func watchExit(of pid: Int32, _ ended: @escaping @MainActor () -> Void) { watchers[pid, default: []].append(ended) }
    func end(_ pid: Int32) {
        alive.remove(pid)
        for watcher in watchers[pid] ?? [] { watcher() }
    }
}

/// TCC functions that only count: never the real ones.
final class FakeTCC: @unchecked Sendable {
    var preflightValue = 2
    var preflights = 0
    var requests = 0
    var answer: Bool? = true

    var functions: TCCFunctions {
        TCCFunctions(preflight: { [self] _ in
            preflights += 1
            return preflightValue
        }, request: { [self] _, completion in
            requests += 1
            if let answer { completion(answer) }
        })
    }
}

/// A launcher that starts nothing and writes down what it was asked.
@MainActor
final class FakeLauncher: HelperLauncher {
    var launched: [(URL, [String])] = []
    var nextPid: Int32 = 4242
    var fail: String?
    var running: Set<Int32> = []
    /// Called after a launch (a test can write the helper's report then).
    var onLaunch: ((Int32, [String]) -> Void)?

    struct Failed: LocalizedError { let errorDescription: String? }

    func launch(application: URL, arguments: [String], completion: @escaping @MainActor (Result<Int32, Error>) -> Void) {
        launched.append((application, arguments))
        if let fail {
            completion(.failure(Failed(errorDescription: fail)))
            return
        }
        let pid = nextPid
        nextPid += 1
        running.insert(pid)
        completion(.success(pid))
        onLaunch?(pid, arguments)
    }

    func isRunning(pid: Int32) -> Bool { running.contains(pid) }
}
