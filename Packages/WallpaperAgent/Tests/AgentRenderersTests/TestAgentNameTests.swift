import AppKit
import Darwin
import Foundation
import Testing
@testable import AgentCore

/// The agents the tests start carry a process name of their own (review of increment 9): the
/// owner's installed agent is `driftglass-agent`, and an agent takes a WebKit helper for its own by
/// the prefix of the helper's Launch Services name. With one name, a test agent could take the
/// owner's web content process for its own and end it (see `TestBinaries.agent`).
@Suite("The test agent's own name", .serialized, .showsWindows)
struct TestAgentNameTests {
    @Test func aTestAgentAndItsWebContentProcessAreNotNamedLikeTheOwnersAgent() async throws {
        #expect(TestBinaries.agent.lastPathComponent == TestBinaries.agentName)
        var built = stat(), named = stat()
        #expect(stat(TestBinaries.builtAgent.path, &built) == 0 && stat(TestBinaries.agent.path, &named) == 0)
        #expect(built.st_ino == named.st_ino, "the test agent is the built agent under another name")

        let agent = try TestAgent()
        try await agent.start(["--no-restore"])
        var buffer = [CChar](repeating: 0, count: 256)
        #expect(proc_name(agent.pid, &buffer, UInt32(buffer.count)) > 0)
        let processName = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        #expect(processName == TestBinaries.agentName)

        let probe = TestBinaries.repository.appendingPathComponent("content/test-items/click-probe", isDirectory: true)
        let set = try await agent.request(["set", probe.path])
        #expect(set.reply.ok, "\(set.reply.error ?? "")")
        let (met, answer) = try await agent.waitForStatus { ($0.wallpaper?.renderer?.web?.contentProcess ?? 0) > 0 }
        #expect(met, "the page plays and its process is known")
        if let page = answer.wallpaper?.renderer?.web?.contentProcess {
            let name = NSRunningApplication(processIdentifier: page)?.localizedName ?? ""
            #expect(name.hasPrefix(TestBinaries.agentName + " "), "the test agent's web content process: \(name)")
            // What the owner's agent takes for its own starts with "driftglass-agent ".
            #expect(!name.hasPrefix("driftglass-agent "), "\(name)")
        }
        await agent.quit()
        #expect(!agent.isRunning)
    }
}
