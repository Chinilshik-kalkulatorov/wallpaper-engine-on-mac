import Foundation
import SceneHostKit
import Testing

extension HostProcessTests {
    /// Every switch of the test host that makes it misbehave, and what the client makes of it.
    /// In each case the host process must be gone and collected at the end.
    @Suite(.serialized) struct Misbehaviour {
        private func makeClient(_ faults: [String], configure: (inout SceneHostClient.Configuration) -> Void = { _ in })
            -> (SceneHostClient, Recorder) {
            var configuration = TestSupport.configuration(faults: faults)
            configuration.terminationGrace = 0.5
            configure(&configuration)
            let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.faults"))
            let recorder = Recorder()
            recorder.attach(to: client)
            return (client, recorder)
        }

        private func startExpectingEnd(_ client: SceneHostClient) async -> SceneHostExit? {
            do {
                _ = try await client.start()
                Issue.record("start should not have succeeded")
                await client.terminate()
                return nil
            } catch SceneHostClientError.hostEnded(let exit) {
                return exit
            } catch {
                Issue.record("unexpected error \(error)")
                return nil
            }
        }

        private func loadParameters(_ item: URL, fps: Double = 60) -> LoadParameters {
            LoadParameters(item: item.path, assets: nil, width: 128, height: 96, fps: fps)
        }

        @Test func aHostThatNeverSaysHelloIsKilledAsHung() async throws {
            let (client, recorder) = makeClient(["no-hello"]) { $0.helloTimeout = 1 }
            let start = Date()
            let exit = await startExpectingEnd(client)
            guard case .hung(let silent)? = exit else { Issue.record("expected hung, got \(String(describing: exit))"); return }
            #expect(silent >= 1 && silent < 3)
            #expect(Date().timeIntervalSince(start) < 5)
            #expect(await TestSupport.waitUntil(timeout: 2) { recorder.exit != nil })
            #expect(exit?.description.contains("hung") == true)
        }

        @Test func aHostWithAnotherProtocolVersionIsRefused() async throws {
            let (client, _) = makeClient(["wrong-protocol"])
            let exit = await startExpectingEnd(client)
            guard case .protocolViolation(let text)? = exit else { Issue.record("expected a violation, got \(String(describing: exit))"); return }
            #expect(text.contains("protocol 99"))
        }

        @Test func garbageBeforeHelloIsAViolation() async throws {
            let (client, _) = makeClient(["garbage-hello"])
            let exit = await startExpectingEnd(client)
            guard case .protocolViolation(let text)? = exit else { Issue.record("expected a violation, got \(String(describing: exit))"); return }
            #expect(text.contains("unreadable line"))
        }

        @Test func aLoadErrorIsReportedAndTheHostLives() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["load-error"])
            _ = try await client.start()
            do {
                _ = try await client.load(loadParameters(scratch.item))
                Issue.record("the load should have failed")
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(event.error == "the test host was told to fail the load")
            }
            #expect(recorder.exit == nil)
            let exit = await client.terminate()
            #expect(exit == .requested)
        }

        @Test func aLoadThatNeverAnswersEndsAsHung() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, _) = makeClient(["hang-on-load"]) { $0.loadTimeout = 1.5 }
            let hello = try await client.start()
            let start = Date()
            do {
                _ = try await client.load(loadParameters(scratch.item))
                Issue.record("the load should not have returned")
            } catch SceneHostClientError.hostEnded(let exit) {
                guard case .hung = exit else { Issue.record("expected hung, got \(exit)"); return }
            }
            let elapsed = Date().timeIntervalSince(start)
            #expect(elapsed >= 1.5 && elapsed < 5, "took \(elapsed) s")
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
        }

        @Test func aCrashDuringLoadFailsTheLoad() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["crash-on-load"])
            let hello = try await client.start()
            do {
                _ = try await client.load(loadParameters(scratch.item))
                Issue.record("the load should not have returned")
            } catch SceneHostClientError.hostEnded(let exit) {
                #expect(exit == .crashed(signal: SIGKILL))
            }
            #expect(await TestSupport.waitUntil(timeout: 2) { recorder.exit == .crashed(signal: SIGKILL) })
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
            // Ending a host that is already gone reports how it went.
            let exit = await client.terminate()
            #expect(exit == .crashed(signal: SIGKILL))
        }

        @Test func aCrashWhileRunningIsReportedOnce() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["crash-after-frames=5"])
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.exit != nil })
            #expect(recorder.exit == .crashed(signal: SIGKILL))
            #expect(recorder.frames.count <= 5)
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
            let waited = await client.waitForExit()
            #expect(waited == .crashed(signal: SIGKILL))
        }

        @Test func aHostThatLeavesByItselfReportsItsStatus() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["exit-after-frames=5"])
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.exit != nil })
            #expect(recorder.exit == .exited(status: 3))
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
        }

        @Test func aHostThatStopsSendingLinesIsKilledAsHung() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["hang-after-frames=5"]) { $0.hangTimeout = 1.5 }
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            let start = Date()
            #expect(await TestSupport.waitUntil(timeout: 6) { recorder.exit != nil })
            guard case .hung(let silent)? = recorder.exit else { Issue.record("expected hung, got \(String(describing: recorder.exit))"); return }
            #expect(silent > 1.5 && silent < 3)
            #expect(Date().timeIntervalSince(start) < 5)
            #expect(recorder.frames.count == 5, "the five frames before the hang were delivered")
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
            // A request after that fails with the reason.
            do {
                try await client.pause()
                Issue.record("should have failed")
            } catch SceneHostClientError.hostEnded(let exit) {
                guard case .hung = exit else { Issue.record("expected hung, got \(exit)"); return }
            }
        }

        @Test func garbageInTheMiddleOfTheStreamEndsTheHost() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["garbage-after-frames=5"])
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.exit != nil })
            guard case .protocolViolation(let text)? = recorder.exit else { Issue.record("expected a violation, got \(String(describing: recorder.exit))"); return }
            #expect(text.contains("unreadable line"))
            #expect(recorder.frames.count <= 6)
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
        }

        @Test func aFatalErrorEndsTheHostWithItsText() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["fatal-after-frames=4"])
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.exit != nil })
            #expect(recorder.exit == .fatalError("the test host was told to fail fatally after 4 frames"))
            #expect(recorder.frames.count == 4)
            #expect(recorder.errors.isEmpty, "a fatal error is the exit reason, not an error callback")
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
        }

        @Test func slowFramesAreSkippedNotQueued() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            // Every frame takes 80 ms at a requested 30 per second: at most 12.5 can be made.
            let (client, recorder) = makeClient(["slow-frames=80"])
            _ = try await client.start()
            _ = try await client.load(loadParameters(scratch.item, fps: 30))
            try await Task.sleep(nanoseconds: 3_000_000_000)
            let frames = recorder.frames
            #expect(frames.count >= 15 && frames.count <= 38, "\(frames.count) frames in 3 s")
            // The scene clock is real time, so the time between frames is the slow frame time,
            // not 1/30 s: late frames were dropped, the clock was not slowed down.
            if let first = frames.first, let last = frames.last, frames.count > 1 {
                let interval = (last.time - first.time) / Double(frames.count - 1)
                #expect(interval > 0.075, "mean scene time between frames: \(interval)")
            }
            let stats = try #require(recorder.stats.last)
            #expect(stats.skipped > 0, "the host counts what it skipped")
            #expect(stats.fps < 14)
            #expect(recorder.exit == nil, "slow is not hung")
            let exit = await client.terminate()
            #expect(exit == .requested)
        }

        @Test func surfacesOfTheWrongSizeAreRefused() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let (client, recorder) = makeClient(["wrong-surface-size"])
            let hello = try await client.start()
            do {
                _ = try await client.load(loadParameters(scratch.item))
                Issue.record("the load should have failed")
            } catch SceneHostClientError.hostEnded(let exit) {
                guard case .protocolViolation(let text) = exit else { Issue.record("expected a violation, got \(exit)"); return }
                #expect(text.contains("surface is 144x96, announced 128x96"), "\(text)")
            }
            #expect(recorder.frames.isEmpty, "no frame of a bad pool is ever delivered")
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
        }

        @Test func aHostThatIgnoresEndOfInputAndSIGTERMIsStillEnded() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            // A host that cannot be talked out of running: its render thread is stuck, so `quit`
            // is never handled; it ignores the end of its input; it ignores SIGTERM. `terminate`
            // has to go all the way to SIGKILL.
            let (client, recorder) = makeClient(["ignore-eof", "ignore-term", "hang-after-frames=3"]) { $0.hangTimeout = 30 }
            let hello = try await client.start()
            _ = try await client.load(loadParameters(scratch.item))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            try await Task.sleep(nanoseconds: 200_000_000)
            let start = Date()
            let exit = await client.terminate()
            let elapsed = Date().timeIntervalSince(start)
            #expect(exit == .requested)
            // Grace 0.5 s for quit and end of input, 0.5 s more for SIGTERM, then SIGKILL.
            #expect(elapsed >= 0.9 && elapsed < 3, "took \(elapsed) s")
            #expect(TestSupport.processIsGone(Int32(hello.pid)))
        }

        @Test func theClientObjectGoingAwayEndsTheHost() async throws {
            var pid: Int32 = 0
            do {
                let (client, _) = makeClient([])
                let hello = try await client.start()
                pid = Int32(hello.pid)
                #expect(!TestSupport.processIsGone(pid))
            }
            // The object is released without `terminate`: its deinit must not leave the host behind.
            let hostPID = pid
            #expect(await TestSupport.waitUntil(timeout: 3) { TestSupport.processIsGone(hostPID) })
        }
    }
}
