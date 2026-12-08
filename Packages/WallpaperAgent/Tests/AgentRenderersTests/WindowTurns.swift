import Darwin
import Foundation
import Testing

/// One test at a time among all the tests that show something: an agent with its window, a scene
/// renderer with its layer and host, a web page, the screensaver, the displays, a capture of a
/// window (increment 9).
///
/// Why: those suites were `.serialized` each, but Swift Testing still ran the suites side by side.
/// Under a full run of the package a web page in a hidden test window was sometimes not painted
/// (another suite's window covered it), a timed count of picture looks came out one higher, and a
/// busy page's process was not seen ended in time; each of those tests passed alone (lesson of
/// 2026-11-29 in docs/PROJECT_LOG.md).
///
/// How: a suite or a test carries `.showsWindows`. The trait is recursive, so every test function of
/// such a suite (also those declared in extensions in other files) gets it, and it takes one turn of
/// a single process-wide gate around each test case. Tests without the trait keep running in
/// parallel with everything. After a test case the gate also waits (at most 10 s) until no agent
/// and no scene host the test started as a child of this process is still running, so that the
/// next window test never meets a window or a host left over from the previous one.
struct ShowsWindows: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    /// Each test case takes its own turn; a suite itself takes none (its tests do, one by one).
    func scopeProvider(for test: Test, testCase: Test.Case?) -> ShowsWindows? {
        testCase == nil ? nil : self
    }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        // A test that already holds the turn (the trait given twice) does not wait for itself.
        if WindowTurn.held {
            try await function()
            return
        }
        await WindowTurn.gate.acquire()
        WindowTurn.note("begin", test)
        do {
            try await WindowTurn.$held.withValue(true) { try await function() }
        } catch {
            await WindowTurn.settle(after: test)
            WindowTurn.note("end", test)
            await WindowTurn.gate.release()
            throw error
        }
        await WindowTurn.settle(after: test)
        WindowTurn.note("end", test)
        await WindowTurn.gate.release()
    }
}

extension Trait where Self == ShowsWindows {
    /// The test (or every test of the suite) shows a window, a layer, a web page or takes a
    /// capture: it runs only while no other such test runs.
    static var showsWindows: Self { ShowsWindows() }
}

enum WindowTurn {
    @TaskLocal static var held = false

    static let gate = Gate()

    /// `DRIFTGLASS_TEST_WINDOW_TURNS=1` prints a line when a turn begins and ends (with the time
    /// in milliseconds and the test's id), so that a full run can be checked for overlaps.
    static let logging = ProcessInfo.processInfo.environment["DRIFTGLASS_TEST_WINDOW_TURNS"] == "1"

    static func note(_ what: String, _ test: Test) {
        guard logging else { return }
        // At the end also what the machine was doing, to tell load and the owner's activity
        // apart from a defect when the test failed.
        let load = what == "end" ? " \(MachineLoad.summary())" : ""
        print("WINDOW TURN \(what) \(Int64(Date().timeIntervalSince1970 * 1000)) \(test.id)\(load)")
    }

    /// A first-come, first-served gate with one turn.
    actor Gate {
        private var busy = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func acquire() async {
            guard busy else {
                busy = true
                return
            }
            await withCheckedContinuation { waiting.append($0) }
        }

        func release() {
            if waiting.isEmpty {
                busy = false
            } else {
                waiting.removeFirst().resume()
            }
        }
    }

    /// Names of the children of this process that belong to a window test.
    static let windowChildren: Set<String> = [TestBinaries.agentName, "driftglass-agent", "scenehost-test", "driftglass-scenehost-mirage",
                                              "driftglass-scenehost-wm"]

    /// Waits until no child of this process with one of those names is alive (zombies do not
    /// count), at most `timeout`. One still there is ended with SIGKILL and named: the test that
    /// left it has failed or is about to (it stopped before its own end, for example at a
    /// `#require`), and every later window test would otherwise find it (a full run of the review
    /// fixes of increment 9: one host left by a test that threw failed fourteen tests after it).
    static func settle(after test: Test, timeout: TimeInterval = 10) async {
        let (left, still) = await settleOrEnd(named: windowChildren, timeout: timeout)
        if !left.isEmpty {
            print("MEASURE window turn: \(left.map { "\($0.name) \($0.pid)" }.joined(separator: ", ")) still running \(Int(timeout)) s after "
                + "\(test.name): ended with SIGKILL\(still.isEmpty ? "" : "; still there: \(still.map(\.pid))")")
        }
    }

    /// The wait, and SIGKILL for what is left: the children left after `timeout`, and those still
    /// there 2 s after the signal.
    static func settleOrEnd(named names: Set<String>, timeout: TimeInterval) async
        -> (left: [(pid: Int32, name: String)], still: [(pid: Int32, name: String)]) {
        let (left, _) = await settle(named: names, timeout: timeout)
        guard !left.isEmpty else { return ([], []) }
        // Read again right before the signal: only a live child of this process is hit.
        for child in liveChildren(named: names) where left.contains(where: { $0.pid == child.pid }) {
            kill(child.pid, SIGKILL)
        }
        let (still, _) = await settle(named: names, timeout: 2)
        return (left, still)
    }

    /// The waiting itself: the children still alive at the end, and how many times it looked.
    /// The pause between two looks ignores cancellation: in a cancelled test `Task.sleep` throws
    /// at once, and a loop on it would read the process table without pause until the deadline,
    /// holding the turn and a core (review of increment 9).
    static func settle(named names: Set<String>, timeout: TimeInterval) async -> (left: [(pid: Int32, name: String)], looks: Int) {
        let deadline = Date().addingTimeInterval(timeout)
        var left = liveChildren(named: names)
        var looks = 1
        while !left.isEmpty, Date() < deadline {
            await pauseIgnoringCancellation(0.05)
            left = liveChildren(named: names)
            looks += 1
        }
        return (left, looks)
    }

    /// A pause that a cancelled task cannot cut short.
    static func pauseIgnoringCancellation(_ seconds: TimeInterval) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { continuation.resume() }
        }
    }

    /// Live (not zombie) child processes of this process whose name is in `names`.
    static func liveChildren(named names: Set<String>) -> [(pid: Int32, name: String)] {
        var pids = [pid_t](repeating: 0, count: 512)
        let bytes = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(getpid()), buffer.baseAddress, Int32(buffer.count))
        }
        guard bytes > 0 else { return [] }
        let count = min(pids.count, Int(bytes) / MemoryLayout<pid_t>.size)
        var found: [(pid: Int32, name: String)] = []
        for pid in pids.prefix(count) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { continue }
            var buffer = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let name = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            if names.contains(name) { found.append((pid, name)) }
        }
        return found
    }
}
