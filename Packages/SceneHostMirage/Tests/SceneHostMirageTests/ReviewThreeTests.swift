import Foundation
import SceneHostKit
import Testing

/// Regression test for the review of increment 3: nothing limited the memory of a scene host.
extension MirageHostTests {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    /// `dg-runaway` binds the tile's colour to a script that never returns and takes a megabyte
    /// with every turn. The engine runs scripts for the first frame it draws before it reports
    /// the load, so this happens while the client still waits for the load, where it allows a
    /// minute of silence. Without a limit the host grew to 25 GB in 28 s on this 8 GB Mac.
    ///
    /// The client's limit is 350 MB here (the default is 1536 MB). This test also keeps a guard
    /// of its own at 1 GB, read from another thread, so that a client whose limit did not work
    /// would fail the test instead of handing the Mac to the kernel.
    @Test func aScriptThatAllocatesWithoutEndIsStoppedAtTheMemoryLimit() async throws {
        let megabyte: UInt64 = 1_048_576
        let finished = Flag(), guardActed = Flag()
        defer { finished.set() }
        try await withMirageHost(configure: { $0.footprintLimit = 350 * megabyte }) { session in
            let pid = try #require(session.client.hostPID)
            DispatchQueue.global(qos: .userInitiated).async {
                while !finished.isSet {
                    if let usage = ProcessMetrics.usage(pid: pid), usage.physicalFootprint > 1024 * megabyte {
                        kill(pid, SIGKILL)
                        guardActed.set()
                        return
                    }
                    usleep(40_000)
                }
            }
            let start = Date()
            do {
                try await session.client.load(session.parameters("dg-runaway", width: 640, height: 360))
                Issue.record("the load of a scene whose script never returns came back")
            } catch SceneHostClientError.hostEnded(let exit) {
                guard case .overBudget(let footprint, let limit) = exit else {
                    Issue.record("expected the memory limit, got: \(exit)")
                    return
                }
                #expect(limit == 350 * megabyte)
                #expect(footprint > limit && footprint < 1024 * megabyte, "\(footprint / megabyte) MB when it was killed")
                print("MEASURE mirage runaway script: killed at \(footprint / megabyte) MB, \(String(format: "%.2f", Date().timeIntervalSince(start))) s after the load was sent (limit 350 MB)")
            }
            finished.set()
            #expect(Date().timeIntervalSince(start) < 30, "long before the load limit of 60 s")
            #expect(!guardActed.isSet, "the test's own guard at 1 GB had to act: the client's limit did not")
            #expect(await MirageSupport.waitUntil(timeout: 3) { MirageSupport.processIsGone(pid) }, "killed and collected")
            #expect(session.recorder.samples.isEmpty, "no frame of such a scene is ever shown")
            // The reason reads well where the agent puts it.
            if case .overBudget? = session.recorder.exit {
                #expect("\(session.recorder.exit!)".hasSuffix("more than the 350 MB a scene host may use, killed"))
            } else {
                Issue.record("onExit got \(String(describing: session.recorder.exit))")
            }
        }
    }

    /// The same host with the same limit and a scene that behaves: left alone.
    @Test func aSceneThatBehavesStaysUnderTheSameLimit() async throws {
        try await withMirageHost(configure: { $0.footprintLimit = 350 * 1_048_576 }) { session in
            let pid = try #require(session.client.hostPID)
            try await session.client.load(session.parameters("dg-synthetic", width: 640, height: 360))
            _ = try await session.frames(30)
            #expect(session.recorder.exit == nil)
            let footprint = ProcessMetrics.usage(pid: pid)?.physicalFootprint ?? 0
            #expect(footprint > 0 && footprint < 350 * 1_048_576, "\(footprint / 1_048_576) MB")
            print("MEASURE mirage dg-synthetic at 640x360 (debug build): host footprint \(footprint / 1_048_576) MB")
        }
    }
}
