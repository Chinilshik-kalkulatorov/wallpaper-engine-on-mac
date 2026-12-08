import Darwin
import Foundation
import Testing

/// The gate of the window tests itself (`WindowTurns.swift`).
@Suite("The turn of the window tests", .serialized)  // both tests start a `cat` and count them
struct WindowTurnTests {
    /// Review of increment 9: in a cancelled task `Task.sleep` throws at once, and the wait for
    /// leftover children looped on it without pause. A child (`/bin/cat` reading a pipe, which no
    /// other test starts; a copy of a system program under a name of its own is killed by the
    /// system for its code signature) lives until the pipe is closed 0.6 s later; the wait,
    /// cancelled from its start, must still pause between its looks (about one every 50 ms) and
    /// see the child gone.
    @Test func theWaitForLeftoverChildrenPausesAlsoWhenCancelled() async throws {
        let name = "cat"
        let input = Pipe()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.standardInput = input
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let writer = input.fileHandleForWriting
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.6) { try? writer.close() }
        #expect(WindowTurn.liveChildren(named: [name]).count == 1, "the child is seen while it runs")

        let began = Date()
        let task = Task { () -> (left: Int, looks: Int, cancelled: Bool) in
            withUnsafeCurrentTask { $0?.cancel() }
            let (left, looks) = await WindowTurn.settle(named: [name], timeout: 5)
            return (left.count, looks, Task.isCancelled)
        }
        let result = await task.value
        let waited = Date().timeIntervalSince(began)
        #expect(result.cancelled, "the wait ran in a cancelled task")
        #expect(result.left == 0, "the child was seen gone")
        #expect(result.looks < 60, "\(result.looks) looks in \(waited) s: the wait did not pause")
        #expect(waited > 0.4 && waited < 4, "\(waited) s")
        #expect(await Self.ended(child), "the child ended")
    }

    /// Waits at most `timeout` seconds for the child to end, without blocking the test's thread.
    /// `Process.waitUntilExit` from an async test once blocked a whole run of the package for good
    /// (2026-12-08: the child was gone and reaped, the wait never returned, and every test after
    /// it stood still).
    static func ended(_ child: Process, timeout: TimeInterval = 10) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while child.isRunning, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        return !child.isRunning
    }

    /// A child that is still there after the wait is ended, so that a test that stopped before
    /// its own end cannot fail the window tests after it.
    @Test func aChildLeftAfterTheWaitIsEnded() async throws {
        let input = Pipe()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.standardInput = input
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let (left, still) = await WindowTurn.settleOrEnd(named: ["cat"], timeout: 0.3)
        #expect(left.map(\.pid) == [child.processIdentifier])
        #expect(still.isEmpty, "\(still)")
        #expect(await Self.ended(child), "the child ended")
        #expect(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL)
        try? input.fileHandleForWriting.close()
    }
}
