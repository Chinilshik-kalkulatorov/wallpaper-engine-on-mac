import Foundation
import IOSurface
import SceneHostKit
import Testing

/// Holds the outcome of a request that runs in a task of its own, so that a test can tell
/// "still waiting" from "finished" without awaiting a call that may never return.
final class RequestOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Void, Error>?
    var value: Result<Void, Error>? { lock.withLock { result } }
    var isDone: Bool { value != nil }

    static func start(_ body: @escaping @Sendable () async throws -> Void) -> RequestOutcome {
        let outcome = RequestOutcome()
        Task {
            do { try await body(); outcome.lock.withLock { outcome.result = .success(()) } }
            catch { outcome.lock.withLock { outcome.result = .failure(error) } }
        }
        return outcome
    }
}

/// The rendezvous name of a running host, read from its command line like any other process of
/// the user could.
func rendezvousName(ofHost pid: Int32) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-o", "args=", "-p", "\(pid)"]
    let pipe = Pipe()
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let words = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init)
    guard let index = words.firstIndex(of: "--rendezvous"), index + 1 < words.count else { return nil }
    return words[index + 1]
}

extension HostProcessTests {
    /// Regression tests for the review of 2026-11-18: hosts that misbehave in ways that used to
    /// crash the client, leave a request waiting for ever, or tear a request line.
    @Suite(.serialized) struct Robustness {

        // MARK: Deep nesting (review finding 1)

        @Test func aDeeplyNestedEventIsAViolationNotACrash() async throws {
            try await withLoadedHost(faults: ["deep-line=500"]) { client, recorder, _, _ in
                let pid = try #require(client.hostPID)
                #expect(await TestSupport.waitUntil(timeout: 5) { recorder.exit != nil })
                guard case .protocolViolation(let text)? = recorder.exit else {
                    Issue.record("expected a violation, got \(String(describing: recorder.exit))")
                    return
                }
                #expect(text.contains("nest deeper than 64"), "\(text)")
                #expect(TestSupport.processIsGone(pid))
            }
        }

        @Test func theHostDropsADeeplyNestedRequestAndLives() throws {
            let process = Process()
            process.executableURL = TestSupport.testHost
            process.arguments = ["--surface-transport", "global-id"]
            let input = Pipe(), output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let deep = NestingTests.setPropertiesLine(arrays: 600)
            input.fileHandleForWriting.write(Data((deep + "\n" + #"{"seq":8,"type":"quit"}"# + "\n").utf8))
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            try? input.fileHandleForWriting.close()
            #expect(process.terminationReason == .exit && process.terminationStatus == 0,
                    "the host must survive: \(process.terminationReason.rawValue) \(process.terminationStatus)")
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            let events = lines.compactMap { try? ProtocolCodec.decodeEvent($0) }
            #expect(events.contains { if case .error(let text, false) = $0 { return text.contains("request dropped") && text.contains("nest") } else { return false } },
                    "\(lines)")
            #expect(events.contains(.reply(ReplyEvent(seq: 8, ok: true))), "\(lines)")
        }

        @Test func aRequestNestedTooDeeplyIsRefusedBeforeItIsSent() async throws {
            try await withLoadedHost { client, recorder, _, _ in
                var value = JSONValue.number(1)
                for _ in 0..<600 { value = .array([value]) }
                do {
                    try await client.setProperties(["topleft": value])
                    Issue.record("should have been refused")
                } catch SceneHostClientError.requestTooDeep(let depth) {
                    #expect(depth == 602)
                }
                try await client.pause()
                try await client.resume()
                #expect(recorder.exit == nil)
            }
        }

        // MARK: Requests without a reply (review finding 2)

        @Test func anOversizedRequestFailsAtOnceAndNothingIsSent() async throws {
            try await withLoadedHost { client, recorder, _, _ in
                let start = Date()
                do {
                    try await client.setProperties(["topleft": .string(String(repeating: "x", count: 1_100_000))])
                    Issue.record("should have been refused")
                } catch SceneHostClientError.requestTooLarge(let bytes) {
                    #expect(bytes > SceneHostProtocolVersion.maximumLineBytes)
                }
                #expect(Date().timeIntervalSince(start) < 1)
                // The stream is intact: the next requests are answered.
                try await client.setProperties(["topleft": "0 0 1"])
                try await client.pause()
                #expect(recorder.exit == nil)
                #expect(recorder.errors.isEmpty, "the host saw nothing to drop: \(recorder.errors)")
            }
        }

        @Test func aHostThatKeepsWritingButNeverAnswersIsKilled() async throws {
            try await withLoadedHost(faults: ["no-reply=pause"], configure: { $0.requestTimeout = 1.5 }) { client, recorder, _, _ in
                let pid = try #require(client.hostPID)
                let start = Date()
                do {
                    try await client.pause()
                    Issue.record("pause should not have returned")
                } catch SceneHostClientError.hostEnded(let exit) {
                    guard case .unanswered(let request, let seconds) = exit else {
                        Issue.record("expected unanswered, got \(exit)")
                        return
                    }
                    #expect(request.hasPrefix("pause"), "\(request)")
                    #expect(seconds >= 1.5)
                }
                let elapsed = Date().timeIntervalSince(start)
                #expect(elapsed >= 1.5 && elapsed < 5, "took \(elapsed) s")
                #expect(recorder.frames.count > 10, "the host was not silent: frames kept coming")
                #expect(await TestSupport.waitUntil(timeout: 2) { recorder.exit != nil })
                #expect(TestSupport.processIsGone(pid))
            }
        }

        @Test func aRequestQueuedBehindASlowOneWaitsForItsTurn() async throws {
            // Every load takes 1.5 s. A pause sent right behind a load is answered about 1.5 s
            // after it was sent; its 1 s allowance counts from the reply before it, not from the
            // moment it was sent, so the host is not killed for working in order.
            try await withLoadedHost(faults: ["slow-load=1500"], configure: { $0.requestTimeout = 1 }) { client, recorder, _, item in
                let reload = Task {
                    try await client.load(LoadParameters(item: item.path, assets: nil, width: 256, height: 160, fps: 60))
                }
                try await Task.sleep(nanoseconds: 100_000_000)
                let start = Date()
                try await client.pause()
                let waited = Date().timeIntervalSince(start)
                #expect(try await reload.value.ok)
                #expect(waited > 1.1, "the pause really waited behind the load, longer than its allowance: \(waited) s")
                #expect(recorder.exit == nil)
            }
        }

        // MARK: Partial writes (review finding 3)

        @Test func aLineTheHostCannotTakeYetIsFinishedLaterNotTorn() async throws {
            try await withLoadedHost { client, recorder, _, _ in
                let pid = try #require(client.hostPID)
                // A stopped host reads nothing; 300 KB is far more than the pipe holds.
                kill(pid, SIGSTOP)
                let big = RequestOutcome.start {
                    try await client.setProperties(["topleft": .string(String(repeating: "x", count: 300_000))])
                }
                let small = RequestOutcome.start { try await client.pointerAndWait(x: 0.5, y: 0.5) }
                try await Task.sleep(nanoseconds: 700_000_000)
                #expect(!big.isDone && !small.isDone, "both wait for the host, neither failed")
                #expect(client.hostPID == pid)
                kill(pid, SIGCONT)
                #expect(await TestSupport.waitUntil(timeout: 5) { big.isDone && small.isDone })
                // The big request arrived whole: the engine read it and refused the value.
                if case .failure(SceneHostClientError.requestFailed(let text))? = big.value {
                    #expect(text.contains("three numbers"), "\(text)")
                } else {
                    Issue.record("expected the engine's refusal, got \(String(describing: big.value))")
                }
                if case .failure(let error)? = small.value { Issue.record("pointer failed: \(error)") }
                try await client.pause()
                try await client.resume()
                #expect(recorder.exit == nil)
                #expect(recorder.errors.isEmpty, "no line was dropped by the host: \(recorder.errors)")
            }
        }

        // MARK: Surface hand-over failure (review finding 6)

        @Test func aFailedHandOverIsAFailedLoadWithItsReason() async throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            // The host takes the last --rendezvous it is given: a name nobody registered.
            var configuration = TestSupport.configuration(extra: ["--rendezvous", "dev.driftglass.scenehost.nobody.\(getpid())"])
            configuration.terminationGrace = 0.5
            let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.handover"))
            _ = try await client.start()
            do {
                _ = try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 48))
                Issue.record("the load should have failed")
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(!event.ok)
                #expect(event.error?.contains("could not be handed over") == true, "\(String(describing: event.error))")
            }
            #expect(client.hostPID != nil, "the host lives on")
            await client.terminate()
        }

        // MARK: Foreign surface messages (review finding 7)

        @Test func aSurfaceMessageFromAnotherProcessIsIgnored() async throws {
            try await withLoadedHost(width: 128, height: 96) { client, recorder, _, _ in
                let pid = try #require(client.hostPID)
                let name = try #require(rendezvousName(ofHost: pid))
                var pool: [SurfaceHandle] = []
                for _ in 0..<3 { pool.append(SurfaceHandle(try #require(SceneSurface.make(width: 128, height: 96)))) }
                // What the next resize of the host will announce: generation 2.
                try SurfaceSender.send(pool, to: name, generation: 2, width: 128, height: 96)
                let loaded = try await client.resize(width: 128, height: 96)
                #expect(loaded.ok)
                #expect(client.statistics.foreignSurfaceMessages == 1)
                recorder.clearFrames()
                #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
                let frame = try #require(recorder.frames.last)
                #expect(frame.generation == 2)
                #expect(frame.quarters[0] == red, "the host's own surfaces are shown, not the foreign ones")
                #expect(recorder.exit == nil)
                #expect(client.hostPID == pid)
            }
        }
    }
}
