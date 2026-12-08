import Darwin
import Foundation
import Testing
@testable import AgentCore

/// `driftglass-agent --remove-web-data` through the real program (increment 9): status 0 only when
/// every store the index lists was removed; another agent holding the lock, an index that cannot
/// be read, or SIGTERM or SIGINT before the end give a non-zero status and a line saying so, and
/// none of them prints the summary line the window app reads.
///
/// The index lists one store with an identifier made up here, which WebKit has never seen, so a
/// removal that does run touches no real store (WebKit has nothing under that identifier).
@Suite("driftglass-agent --remove-web-data", .serialized)
struct RemoveWebDataTests {
    /// A test agent's run-time directory with an index of one invented store.
    private func agentWithIndex(_ extra: [String: String] = [:]) throws -> (TestAgent, URL, String) {
        let agent = try TestAgent(environment: extra)
        let index = agent.runtime.appendingPathComponent("cache/web/stores.json")
        try FileManager.default.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        let identifier = UUID().uuidString
        try Data(#"{"version":1,"stores":{"invented-item":"\#(identifier)"}}"#.utf8).write(to: index)
        return (agent, index, identifier)
    }

    private func indexLists(_ index: URL, _ identifier: String) -> Bool {
        ((try? String(contentsOf: index, encoding: .utf8)) ?? "").contains(identifier)
    }

    private static let summary = "web data store(s) removed"

    @Test(.showsWindows)
    func anotherAgentHoldingTheLockIsAFailureThatSaysSo() async throws {
        let (agent, index, identifier) = try agentWithIndex()
        try await agent.start(["--no-restore"])
        let held = await TestAgent.run(TestBinaries.agent, ["--remove-web-data"], environment: agent.environment, timeout: 30)
        #expect(held.status == WebDataRemoval.lockHeldStatus, "\(held.status) \(held.error)")
        #expect(held.error.contains("another agent is using this run-time directory (pid \(agent.pid))"), "\(held.error)")
        #expect(held.error.contains("no web data store was removed"), "\(held.error)")
        #expect(!held.output.contains(Self.summary), "no summary line while the lock is held: \(held.output)")
        #expect(indexLists(index, identifier), "the index is untouched")
        #expect((try await agent.status()).reply.state.pid == agent.pid, "the agent was not disturbed")
        await agent.quit()
        #expect(!agent.isRunning)

        // With the lock free the same run removes it and ends with 0.
        let free = await TestAgent.run(TestBinaries.agent, ["--remove-web-data"], environment: agent.environment, timeout: 60)
        #expect(free.status == WebDataRemoval.removedStatus, "\(free.status) \(free.error)")
        #expect(free.output.contains("removing 1 recorded web data store(s)"), "\(free.output)")
        #expect(free.output.hasSuffix("1 of 1 web data store(s) removed\n"), "\(free.output)")
        #expect(!FileManager.default.fileExists(atPath: index.path))
    }

    @Test(arguments: [SIGTERM, SIGINT])
    func aSignalBeforeTheEndIsAFailureThatSaysSo(_ number: Int32) async throws {
        let (agent, index, identifier) = try agentWithIndex(["DRIFTGLASS_TEST_HOOKS": "1",
                                                             WebDataRemoval.testDelayVariable: "30"])
        try await agent.start(["--remove-web-data"], waitForAnswer: false)
        let output = agent.runtime.appendingPathComponent("agent.stdout")
        // The run has taken the lock and read the index: it is in the middle.
        let deadline = Date().addingTimeInterval(20)
        var started = false
        while !started, Date() < deadline, agent.isRunning {
            started = ((try? String(contentsOf: output, encoding: .utf8)) ?? "").contains("removing 1 recorded web data store(s)")
            if !started { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        try #require(started, "the removal did not start: \(agent.standardError)")
        agent.signal(number)
        let status = await agent.waitForExit(timeout: 10)
        #expect(status == WebDataRemoval.interruptedStatus(number), "\(String(describing: status))")
        let name = number == SIGINT ? "SIGINT" : "SIGTERM"
        #expect(agent.standardError.contains("--remove-web-data was stopped by \(name) before the end"), "\(agent.standardError)")
        let printed = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        #expect(!printed.contains(Self.summary), "no summary line after a signal: \(printed)")
        #expect(indexLists(index, identifier), "the index still lists the store")
    }

    /// Review of increment 9: a signal after the summary line, while the process ends, gave the
    /// line that it was stopped before the end and 143 after a complete "1 of 1". Once the end is
    /// reached a signal ends the process with the run's real status and says nothing.
    @Test(arguments: [SIGTERM, SIGINT])
    func aSignalAfterTheEndKeepsTheRealStatus(_ number: Int32) async throws {
        let (agent, index, _) = try agentWithIndex(["DRIFTGLASS_TEST_HOOKS": "1",
                                                    WebDataRemoval.testEndDelayVariable: "30"])
        try await agent.start(["--remove-web-data"], waitForAnswer: false)
        let output = agent.runtime.appendingPathComponent("agent.stdout")
        let deadline = Date().addingTimeInterval(30)
        var ended = false
        while !ended, Date() < deadline, agent.isRunning {
            ended = ((try? String(contentsOf: output, encoding: .utf8)) ?? "").contains("1 of 1 web data store(s) removed")
            if !ended { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        try #require(ended, "the removal did not reach its end: \(agent.standardError)")
        #expect(agent.isRunning, "the run waits after its summary line (test hook)")
        agent.signal(number)
        let status = await agent.waitForExit(timeout: 10)
        #expect(status == WebDataRemoval.removedStatus, "\(String(describing: status)) \(agent.standardError)")
        #expect(!agent.standardError.contains("before the end"), "\(agent.standardError)")
        #expect(!FileManager.default.fileExists(atPath: index.path), "the index went with the stores")
    }

    @Test func aSignalAtTheVeryStartIsNotASuccessEither() async throws {
        let (agent, _, _) = try agentWithIndex()
        try await agent.start(["--remove-web-data"], waitForAnswer: false)
        agent.signal(SIGTERM)
        let status = await agent.waitForExit(timeout: 10)
        // Before the handler is installed the signal itself ends the process (1000 + 15 here);
        // after, the handler does (143). Never 0.
        #expect(status == 143 || status == 1015, "\(String(describing: status)) \(agent.standardError)")
    }

    @Test func anIndexThatCannotBeReadIsAFailureThatSaysSo() async throws {
        let agent = try TestAgent()
        let index = agent.runtime.appendingPathComponent("cache/web/stores.json")
        try FileManager.default.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not an index".utf8).write(to: index)
        let outcome = await TestAgent.run(TestBinaries.agent, ["--remove-web-data"], environment: agent.environment, timeout: 30)
        #expect(outcome.status == WebDataRemoval.incompleteStatus, "\(outcome.status) \(outcome.error)")
        #expect(outcome.error.contains("the index of web data stores cannot be read"), "\(outcome.error)")
        #expect(!outcome.output.contains(Self.summary), "\(outcome.output)")
        #expect(FileManager.default.fileExists(atPath: index.path), "nothing was removed")
    }
}
