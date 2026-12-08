import Foundation
import IOSurface
import SceneHostKit
import Testing

/// Regression tests for the review of increment 3: the footprint limit of a host, ending a host
/// without waiting, and what the client says about the pool.
///
/// The test host's memory faults take exactly as much as they name and never more, so a client
/// whose limit did not work would leave a host of a few hundred megabytes, not a runaway.
@Suite(.serialized) struct FootprintLimitTests {
    private static let megabyte: UInt64 = 1_048_576

    private func makeClient(_ faults: [String], limit: UInt64?) -> (SceneHostClient, Recorder) {
        var configuration = TestSupport.configuration(faults: faults)
        configuration.terminationGrace = 0.5
        configuration.footprintLimit = limit
        let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.footprint"))
        let recorder = Recorder()
        recorder.attach(to: client)
        return (client, recorder)
    }

    private func loadParameters(_ item: URL) -> LoadParameters {
        LoadParameters(item: item.path, assets: nil, width: 128, height: 96, fps: 60)
    }

    @Test func theDefaultLimitIsOneAndAHalfGigabytes() {
        #expect(SceneHostClient.defaultFootprintLimit == 1536 * Self.megabyte)
        #expect(SceneHostClient.Configuration(executable: TestSupport.testHost).footprintLimit == SceneHostClient.defaultFootprintLimit)
        let exit = SceneHostExit.overBudget(footprintBytes: 1612 * Self.megabyte, limitBytes: 1536 * Self.megabyte)
        #expect(exit.description == "used 1612 MB of memory, more than the 1536 MB a scene host may use, killed")
    }

    /// The case of the review: a scene script that allocates without end while the scene loads,
    /// where the client allows a minute of silence. The host is killed as soon as it is over.
    @Test func aHostThatGrowsWhileItLoadsIsKilledAtTheLimit() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        // 600 MB at 8 MB every 20 ms would take a second and a half; the limit is 120 MB.
        let (client, recorder) = makeClient(["grow-on-load=600"], limit: 120 * Self.megabyte)
        let hello = try await client.start()
        let start = Date()
        do {
            _ = try await client.load(loadParameters(scratch.item))
            Issue.record("the load should have failed")
        } catch SceneHostClientError.hostEnded(let exit) {
            guard case .overBudget(let footprint, let limit) = exit else {
                Issue.record("expected overBudget, got \(exit)")
                return
            }
            #expect(limit == 120 * Self.megabyte)
            // Sampled four times a second while it grows by 400 MB a second.
            #expect(footprint > limit && footprint < 500 * Self.megabyte, "\(footprint / Self.megabyte) MB")
        }
        #expect(Date().timeIntervalSince(start) < 3, "killed long before the load limit: \(Date().timeIntervalSince(start)) s")
        #expect(await TestSupport.waitUntil(timeout: 3) { recorder.exit != nil })
        guard case .overBudget? = recorder.exit else {
            Issue.record("onExit got \(String(describing: recorder.exit))")
            return
        }
        #expect(TestSupport.processIsGone(Int32(hello.pid)), "killed and collected")
    }

    @Test func aHostThatGrowsWhileItPlaysIsKilledAtTheLimit() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let (client, recorder) = makeClient(["grow-while-running=240"], limit: 100 * Self.megabyte)
        let hello = try await client.start()
        _ = try await client.load(loadParameters(scratch.item))
        #expect(await TestSupport.waitUntil(timeout: 8) { recorder.exit != nil }, "the host was not ended")
        guard case .overBudget(let footprint, let limit)? = recorder.exit else {
            Issue.record("expected overBudget, got \(String(describing: recorder.exit))")
            await client.terminate()
            return
        }
        #expect(footprint > limit && footprint < 300 * Self.megabyte, "\(footprint / Self.megabyte) MB")
        #expect(recorder.frames.count >= 10, "it played until then: \(recorder.frames.count) frames")
        #expect(TestSupport.processIsGone(Int32(hello.pid)))
        // A request afterwards fails with the reason.
        do {
            try await client.pause()
            Issue.record("should have failed")
        } catch SceneHostClientError.hostEnded(let exit) {
            guard case .overBudget = exit else { Issue.record("expected overBudget, got \(exit)"); return }
        }
    }

    /// Under the limit, and without one, the same host is left alone.
    @Test func aHostUnderTheLimitOrWithoutOneIsLeftAlone() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        for limit in [UInt64?.some(600 * Self.megabyte), nil] {
            let (client, recorder) = makeClient(["grow-on-load=160"], limit: limit)
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 20 })
            try await Task.sleep(nanoseconds: 600_000_000)
            #expect(recorder.exit == nil, "limit \(String(describing: limit)): \(String(describing: recorder.exit))")
            let footprint = ProcessMetrics.usage(pid: Int32(hello.pid))?.physicalFootprint ?? 0
            #expect(footprint > 150 * Self.megabyte, "the fault really takes the memory: \(footprint / Self.megabyte) MB")
            #expect(await client.terminate() == .requested)
        }
    }
}

@Suite(.serialized) struct EndingWithoutWaitingTests {
    private func loadParameters(_ item: URL) -> LoadParameters {
        LoadParameters(item: item.path, assets: nil, width: 128, height: 96, fps: 60)
    }

    /// A client process that is about to exit cannot wait for a host: `killNow` ends one that
    /// hangs, ignores the end of its input and ignores SIGTERM, before it returns.
    @Test func killNowEndsAHostThatCooperatesWithNothing() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        var configuration = TestSupport.configuration(faults: ["ignore-eof", "ignore-term", "hang-after-frames=3"])
        configuration.hangTimeout = 30
        let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.kill"))
        let recorder = Recorder()
        recorder.attach(to: client)
        let hello = try await client.start()
        _ = try await client.load(loadParameters(scratch.item))
        #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
        let pid = Int32(hello.pid)
        #expect(client.hostPID == pid)

        let start = Date()
        client.killNow()
        // Nothing asynchronous of this process has to run for the host to die: only the kernel.
        #expect(await TestSupport.waitUntil(timeout: 2) { TestSupport.processIsGone(pid) }, "the host is still there")
        #expect(Date().timeIntervalSince(start) < 1.5)
        #expect(await client.waitForExit() == .requested, "ended by the client, not a crash")
        #expect(client.hostPID == nil)
        // Again, and after the end: harmless.
        client.killNow()
        #expect(await client.terminate() == .requested)
    }

    @Test func killNowBeforeTheStartDoesNothing() async throws {
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test.kill"))
        client.killNow()
        let hello = try await client.start()
        #expect(hello.pid > 0, "the client can still be started")
        #expect(await client.terminate() == .requested)
    }

    /// `beginTermination` is `terminate` for code that cannot wait.
    @Test func beginTerminationEndsACooperativeHostAndReportsIt() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test.kill"))
        let recorder = Recorder()
        recorder.attach(to: client)
        let hello = try await client.start()
        _ = try await client.load(loadParameters(scratch.item))
        client.beginTermination()
        client.beginTermination()
        #expect(await client.waitForExit() == .requested)
        #expect(TestSupport.processIsGone(Int32(hello.pid)))
        #expect(await TestSupport.waitUntil(timeout: 2) { recorder.exit == .requested })
    }
}

@Suite(.serialized) struct PoolFigureTests {
    /// The client says how large the pool is and how many of its surfaces are in use, so that a
    /// client that gave up a mark can tell whether it may take it again.
    @Test func theClientCountsTheSurfacesInUse() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            let surfaces = PoolExhaustionTests.Surfaces()
            recorder.setFrameHook { surfaces.note($0.surface) }
            #expect(await TestSupport.waitUntil(timeout: 5) { surfaces.all.count == 3 })
            #expect(await TestSupport.waitUntil(timeout: 3) { client.statistics.poolSurfaces == 3 })
            // This client holds the delivered frame, and for a moment the one that waits.
            #expect(await TestSupport.waitUntil(timeout: 3) { (1...2).contains(client.statistics.surfacesInUse) },
                    "\(client.statistics.surfacesInUse)")

            // One surface held from outside, like a screen capture does: one more for good.
            let held = surfaces.all[0]
            IOSurfaceIncrementUseCount(held)
            try await Task.sleep(nanoseconds: 600_000_000)
            var samples: [Int] = []
            for _ in 0..<8 {
                samples.append(client.statistics.surfacesInUse)
                try await Task.sleep(nanoseconds: 130_000_000)
            }
            #expect(samples.allSatisfy { $0 >= 2 }, "\(samples)")
            #expect(client.statistics.poolExhaustedSeconds < 0.5, "one surface is still free: the host draws")

            IOSurfaceDecrementUseCount(held)
            #expect(await TestSupport.waitUntil(timeout: 3) { client.statistics.surfacesInUse == 1 })
        }
    }
}

@Suite(.serialized) struct RequestOrderTests {
    /// Requests made one after another from one actor reach the host in that order. They did
    /// not: each `async` request method first moved to the global executor, so a `pause()` and a
    /// `resume()` started from two tasks of the main actor could arrive as resume, pause, and
    /// the host stayed paused behind a client that believed it was playing (seen once in the
    /// agent's tests, where a pause is followed by a resume without a suspension in between).
    @Test func aPauseAndAResumeFromTwoTasksArriveInThatOrder() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            var stoodAfter: [Int] = []
            for round in 0..<60 {
                // Exactly what the agent's scene renderer did: one task per request.
                let pausing = Task { @MainActor in try await client.pause() }
                let resuming = Task { @MainActor in try await client.resume() }
                try await pausing.value
                try await resuming.value
                // Resumed last, so frames must flow. (At 60 a second: five in 0.4 s is generous.)
                recorder.clearFrames()
                if !(await TestSupport.waitUntil(timeout: 0.4) { recorder.frames.count >= 2 }) {
                    stoodAfter.append(round)
                    try await client.resume()
                }
            }
            #expect(stoodAfter.isEmpty, "the host was left paused after pause, resume in rounds \(stoodAfter)")
        }
    }

    /// `post` queues before it returns, so its order is the order of the calls, also from code
    /// that is not asynchronous. The replies come back in the same order.
    @Test func postedRequestsArriveInTheOrderOfTheCalls() async throws {
        final class Order: @unchecked Sendable {
            private let lock = NSLock()
            private var list: [Int] = []
            private var failures: [String] = []
            func note(_ sequence: Int) { lock.withLock { list.append(sequence) } }
            func fail(_ text: String) { lock.withLock { failures.append(text) } }
            var sequences: [Int] { lock.withLock { list } }
            var problems: [String] { lock.withLock { failures } }
        }
        try await withLoadedHost { client, recorder, _, _ in
            let order = Order()
            for index in 0..<200 {
                client.post(index % 2 == 0 ? .pause : .resume) { result in
                    switch result {
                    case .success(let outcome):
                        if outcome.reply.ok { order.note(outcome.reply.seq) } else { order.fail(outcome.reply.error ?? "refused") }
                    case .failure(let error):
                        order.fail("\(error)")
                    }
                }
            }
            #expect(await TestSupport.waitUntil(timeout: 10) { order.sequences.count + order.problems.count == 200 })
            #expect(order.problems.isEmpty, "\(order.problems.prefix(3))")
            #expect(order.sequences == order.sequences.sorted() && Set(order.sequences).count == 200, "the replies came back out of order")
            // The last one was a resume.
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 5 }, "the host is paused after 100 pairs of pause, resume")
            #expect(client.statistics.host?.paused != true || recorder.frames.count >= 5)

            // The outcome of a posted resize is read like that of the asynchronous one.
            let resized = Order()
            client.post(.resize(width: 96, height: 64, fps: nil)) { result in
                if case .success(let outcome) = result, let loaded = try? SceneHostClient.loadResult(outcome), loaded.ok {
                    resized.note(outcome.reply.seq)
                } else {
                    resized.fail("\(result)")
                }
            }
            #expect(await TestSupport.waitUntil(timeout: 5) { resized.sequences.count == 1 }, "\(resized.problems)")
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.width == 96 })
        }
    }

    @Test func aRequestPostedToAHostThatIsNotRunningFailsCleanly() async throws {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var text: String?
            func set(_ value: String) { lock.withLock { text = value } }
            var value: String? { lock.withLock { text } }
        }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test.order"))
        let before = Box()
        client.post(.pause) { result in
            if case .failure(SceneHostClientError.notRunning) = result { before.set("notRunning") } else { before.set("\(result)") }
        }
        #expect(await TestSupport.waitUntil(timeout: 2) { before.value != nil })
        #expect(before.value == "notRunning")
        _ = try await client.start()
        await client.terminate()
        let after = Box()
        client.post(.resume) { result in
            if case .failure(SceneHostClientError.hostEnded(.requested)) = result { after.set("ended") } else { after.set("\(result)") }
        }
        #expect(await TestSupport.waitUntil(timeout: 2) { after.value != nil })
        #expect(after.value == "ended")
    }
}

