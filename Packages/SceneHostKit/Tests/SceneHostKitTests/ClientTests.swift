import Foundation
import IOSurface
import SceneHostKit
import Testing

/// Everything that starts host processes runs one test at a time: the tests measure timing, and
/// this Mac is short of memory.
@Suite(.serialized) struct HostProcessTests {

    // MARK: Start and load

    @Test func helloNamesTheEngineAndTheProtocol() async throws {
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(hello.protocolVersion == 1)
        #expect(hello.engine == "test-pattern")
        #expect(hello.engineVersion == "1")
        #expect(hello.transport == .machRendezvous)
        #expect(hello.maximumWidth == 2560 && hello.maximumHeight == 1664)
        #expect(client.hostPID == Int32(hello.pid))
        let pid = Int32(hello.pid)
        #expect(await client.terminate() == .requested)
        #expect(client.hostPID == nil)
        #expect(TestSupport.processIsGone(pid), "the host must be gone and collected")
        // Ending twice is harmless.
        #expect(await client.terminate() == .requested)
    }

    @Test func startingTwiceIsRefused() async throws {
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        _ = try await client.start()
        await #expect(throws: SceneHostClientError.self) { _ = try await client.start() }
        await client.terminate()
    }

    @Test func anExecutableThatDoesNotExistIsAStartFailure() async throws {
        let configuration = SceneHostClient.Configuration(executable: URL(fileURLWithPath: "/nonexistent/scenehost"))
        let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test"))
        let recorder = Recorder()
        recorder.attach(to: client)
        do {
            _ = try await client.start()
            Issue.record("start should have failed")
        } catch SceneHostClientError.hostEnded(let exit) {
            guard case .startFailed = exit else { Issue.record("unexpected exit \(exit)"); return }
        }
        #expect(await TestSupport.waitUntil(timeout: 2) { recorder.exit != nil })
    }

    @Test func loadReportsWhatTheHostLoaded() async throws {
        try await withLoadedHost { _, _, loaded, _ in
            #expect(loaded.ok)
            #expect(loaded.error == nil)
            #expect(loaded.sceneWidth == 256 && loaded.sceneHeight == 160)
            #expect(loaded.drawableObjects == 1 && loaded.layersBuilt == 1)
            #expect(loaded.diagnostics == ["generated pattern, no engine"])
            #expect(loaded.properties.map(\.name) == ["topleft", "bottomright"])
            #expect(loaded.properties.first?.type == "color")
            #expect(loaded.properties.first?.value == "1 0 0")
            #expect(loaded.issues.isEmpty && loaded.unresolved.isEmpty)
        }
    }

    // MARK: Frames

    /// The asymmetric pattern read back on the client side: a flipped or mirrored picture or
    /// swapped colour channels would put the wrong colour in a quarter.
    @Test func framesArriveTopRowFirstInBGRA() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 10 })
            for frame in recorder.frames.prefix(10) {
                #expect(frame.width == 256 && frame.height == 160)
                #expect(frame.quarters == [red, green, blue, white], "frame \(frame.number): \(frame.quarters)")
                // The moving part: the bar is where the frame number says.
                #expect(frame.barX == Recorder.expectedBarX(frame: frame.number, width: 256), "frame \(frame.number)")
            }
            #expect(client.statistics.framesDelivered >= 10)
        }
    }

    @Test func frameNumbersAndSceneTimeIncrease() async throws {
        try await withLoadedHost(fps: 30) { _, recorder, _, _ in
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let frames = recorder.frames
            // 30 per second for two seconds; a loaded machine may lose some, never gain any.
            #expect(frames.count >= 30 && frames.count <= 64, "\(frames.count) frames in 2 s at 30 fps")
            for (previous, next) in zip(frames, frames.dropFirst()) {
                #expect(next.number > previous.number)
                #expect(next.time > previous.time)
                #expect(next.generation == previous.generation)
            }
            // The scene clock is real time: about 1/30 s per frame number.
            if let first = frames.first, let last = frames.last, last.number > first.number {
                let perFrame = (last.time - first.time) / Double(last.number - first.number)
                #expect(perFrame > 0.030 && perFrame < 0.050, "seconds per frame number: \(perFrame)")
            }
            #expect(frames.first?.number == 1)
        }
    }

    /// The surface a frame handler is looking at must not change under it, however long it looks:
    /// the client marks it in use and the host skips surfaces that are.
    @Test func aSurfaceBeingShownIsNeverDrawnInto() async throws {
        try await withLoadedHost(fps: 120) { client, recorder, _, _ in
            let mismatches = Counter()
            let checked = Counter()
            recorder.setFrameHook { frame in
                let expected = Recorder.expectedBarX(frame: frame.number, width: frame.width)
                // Look at the frame for 60 ms: seven frame periods of the host.
                for _ in 0..<6 {
                    if Recorder.findBar(frame.surface) != expected || SceneSurface.frameNumber(frame.surface) != frame.number {
                        mismatches.increment()
                    }
                    usleep(10_000)
                }
                checked.increment()
            }
            #expect(await TestSupport.waitUntil(timeout: 10) { checked.value >= 20 })
            recorder.setFrameHook(nil)
            #expect(mismatches.value == 0)
            // The host did keep trying meanwhile: frames were dropped or skipped, not queued.
            let statistics = client.statistics
            #expect(statistics.framesDelivered < statistics.framesReceived + 1)
        }
    }

    @Test func aSlowConsumerGetsTheNewestFrameNotAQueue() async throws {
        try await withLoadedHost(extra: ["--pool", "6"], fps: 120) { client, recorder, _, _ in
            recorder.setFrameHook { _ in usleep(100_000) }
            try await Task.sleep(nanoseconds: 1_500_000_000)
            recorder.setFrameHook(nil)
            let frames = recorder.frames
            #expect(frames.count >= 5 && frames.count <= 20, "\(frames.count) frames delivered in 1.5 s with a 100 ms handler")
            // Frame numbers jump: the frames in between were dropped, not delivered late.
            if let first = frames.first, let last = frames.last {
                #expect(last.number - first.number > Int64(frames.count) * 2)
            }
            #expect(client.statistics.framesDroppedLate > 0)
        }
    }

    // MARK: Requests

    @Test func aPropertyChangesThePicture() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters.first == red)
            try await client.setProperties(["topleft": "0 0.5 1"])
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters == [PixelRGBA(0, 128, 255), green, blue, white])
        }
    }

    @Test func aPropertyOverrideAtLoadIsApplied() async throws {
        try await withLoadedHost(properties: ["topleft": "1 1 0"]) { _, recorder, loaded, _ in
            #expect(loaded.properties.first?.value == "1 1 0")
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters.first == PixelRGBA(255, 255, 0))
        }
    }

    @Test func aRefusedRequestCarriesTheHostsText() async throws {
        try await withLoadedHost { client, _, _, _ in
            do {
                try await client.setProperties(["nosuchproperty": 1])
                Issue.record("should have failed")
            } catch SceneHostClientError.requestFailed(let text) {
                #expect(text.contains("nosuchproperty"))
            }
            // The host is still fine afterwards.
            try await client.setProperties(["topleft": "0 0 0"])
        }
    }

    @Test func thePointerReachesTheHost() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            // Bottom-right quarter, at (0.75, 0.75): pixel (191, 119) of 256x160.
            recorder.sampleAlso([(191, 119)])
            try await client.pointerAndWait(x: 0.75, y: 0.75, buttons: 0)
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.extra == [PixelRGBA(0, 255, 255)], "cyan square without a button")
            try await client.pointerAndWait(x: 0.75, y: 0.75, buttons: 1)
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.extra == [PixelRGBA(255, 0, 255)], "magenta square with button 1")
            // The fire-and-forget form arrives too: the square is gone from this place. The button
            // came up with it, which makes a click, and the test host marks where it began (orange).
            client.pointer(x: 0.25, y: 0.75, buttons: 0)
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.extra == [PixelRGBA(255, 128, 0)] })
        }
    }

    @Test func pauseStopsFramesAndTheSceneClock() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 5 })
            try await client.pause()
            // A frame that was already on its way may still arrive.
            try await Task.sleep(nanoseconds: 200_000_000)
            let lastBefore = try #require(recorder.frames.last)
            recorder.clearFrames()
            recorder.clearStats()
            try await Task.sleep(nanoseconds: 2_600_000_000)
            #expect(recorder.frames.isEmpty, "no frame while paused")
            // The keep-alive goes on, and says paused.
            let stats = recorder.stats
            #expect(!stats.isEmpty && stats.count <= 2, "\(stats.count) stats lines in 2.6 s of pause")
            #expect(stats.allSatisfy { $0.paused && $0.loaded })
            #expect(recorder.exit == nil, "a paused host is not a hung host")
            // Pausing twice is fine.
            try await client.pause()

            try await client.resume()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            let firstAfter = try #require(recorder.frames.first)
            #expect(firstAfter.number > lastBefore.number && firstAfter.number <= lastBefore.number + 3,
                    "frame numbers continue: \(lastBefore.number) then \(firstAfter.number)")
            // 2.8 s passed on the wall; the scene clock did not move with it.
            #expect(firstAfter.time - lastBefore.time < 0.5, "scene time went from \(lastBefore.time) to \(firstAfter.time)")
            #expect(firstAfter.time >= lastBefore.time)
        }
    }

    @Test func resizeMakesANewPool() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            let before = try #require(recorder.frames.last)
            let loaded = try await client.resize(width: 320, height: 100, fps: 30)
            #expect(loaded.ok && loaded.sceneWidth == 320 && loaded.sceneHeight == 100)
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            let after = try #require(recorder.frames.last)
            #expect(after.width == 320 && after.height == 100)
            #expect(after.generation == before.generation + 1)
            #expect(after.quarters == [red, green, blue, white])
            #expect(after.number > before.number, "frame numbers go on across a resize")
            #expect(after.time > before.time, "the scene clock goes on across a resize")
            // A size the host refuses leaves the scene as it is.
            do {
                _ = try await client.resize(width: 4000, height: 100)
                Issue.record("should have failed")
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(event.error?.contains("above the limit") == true)
            }
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 2 })
            #expect(recorder.frames.last?.width == 320)
        }
    }

    @Test func unloadStopsFramesAndTheHostCanLoadAgain() async throws {
        try await withLoadedHost { client, recorder, _, item in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            try await client.unload()
            try await Task.sleep(nanoseconds: 200_000_000)
            recorder.clearFrames()
            recorder.clearStats()
            try await Task.sleep(nanoseconds: 2_400_000_000)
            #expect(recorder.frames.isEmpty)
            #expect(recorder.stats.allSatisfy { !$0.loaded }, "stats say that nothing is loaded")
            #expect(!recorder.stats.isEmpty, "the keep-alive continues without a scene")
            // Requests that need a scene are refused with a text.
            for attempt in ["pause", "resume", "setProperties", "pointer", "resize"] {
                do {
                    switch attempt {
                    case "pause": try await client.pause()
                    case "resume": try await client.resume()
                    case "setProperties": try await client.setProperties(["topleft": "0 0 0"])
                    case "pointer": try await client.pointerAndWait(x: 0, y: 0)
                    default: _ = try await client.resize(width: 100, height: 100)
                    }
                    Issue.record("\(attempt) should have failed")
                } catch SceneHostClientError.requestFailed(let text) {
                    #expect(text == "no scene is loaded", "\(attempt): \(text)")
                }
            }
            // Unloading twice is fine.
            try await client.unload()
            let loaded = try await client.load(LoadParameters(item: item.path, assets: nil, width: 128, height: 96, fps: 60))
            #expect(loaded.ok)
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.first?.number == 1, "frame numbers start again after a load")
            #expect(recorder.frames.last?.width == 128)
        }
    }

    @Test func aFailedLoadSaysWhyAndLeavesTheHostUsable() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        let recorder = Recorder()
        recorder.attach(to: client)
        _ = try await client.start()
        func failure(_ parameters: LoadParameters) async -> String? {
            do {
                _ = try await client.load(parameters)
                return nil
            } catch SceneHostClientError.loadFailed(let event) {
                #expect(!event.ok)
                return event.error
            } catch {
                return "unexpected: \(error)"
            }
        }
        let missing = scratch.root.appendingPathComponent("no-such-item").path
        #expect(await failure(LoadParameters(item: missing, assets: nil, width: 64, height: 64)) == "item folder not found: \(missing)")
        #expect(await failure(LoadParameters(item: "relative/path", assets: nil, width: 64, height: 64)) == "item must be an absolute path")
        #expect(await failure(LoadParameters(item: scratch.item.path, assets: nil, width: 2561, height: 64))?.contains("above the limit of 2560x1664") == true)
        #expect(await failure(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 1665))?.contains("above the limit") == true)
        #expect(await failure(LoadParameters(item: scratch.item.path, assets: nil, width: 8, height: 64))?.contains("too small") == true)
        #expect(await failure(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, fps: 0))?.contains("frame rate") == true)
        #expect(await failure(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, fps: 1000))?.contains("frame rate") == true)
        #expect(await failure(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, properties: ["bogus": 1]))?.contains("bogus") == true)
        #expect(recorder.frames.isEmpty)
        // Still alive and able to load.
        let loaded = try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 2560, height: 1664, fps: 30))
        #expect(loaded.ok)
        #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 2 })
        #expect(recorder.frames.last?.width == 2560 && recorder.frames.last?.height == 1664)
        #expect(recorder.frames.last?.quarters == [red, green, blue, white])
        #expect(await client.terminate() == .requested)
    }

    @Test func requestsAfterTheEndFailCleanly() async throws {
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        await #expect(throws: SceneHostClientError.self) { try await client.pause() }      // not started
        _ = try await client.start()
        await client.terminate()
        do {
            try await client.pause()
            Issue.record("should have failed")
        } catch SceneHostClientError.hostEnded(let exit) {
            #expect(exit == .requested)
        }
    }

    // MARK: Transports and several hosts

    @Test func theGlobalIdFallbackDeliversTheSamePicture() async throws {
        try await withLoadedHost(transport: .globalID) { _, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 5 })
            for frame in recorder.frames.prefix(5) {
                #expect(frame.quarters == [red, green, blue, white])
                #expect(frame.barX == Recorder.expectedBarX(frame: frame.number, width: 256))
            }
        }
    }

    @Test func twoHostsOfOneClientProcessDoNotMix() async throws {
        try await withLoadedHost(width: 128, height: 64, properties: ["topleft": "0 1 1"]) { _, first, _, _ in
            try await withLoadedHost(width: 200, height: 120) { _, second, _, _ in
                #expect(await TestSupport.waitUntil(timeout: 5) { first.frames.count >= 5 && second.frames.count >= 5 })
                #expect(first.frames.allSatisfy { $0.width == 128 && $0.quarters.first == PixelRGBA(0, 255, 255) })
                #expect(second.frames.allSatisfy { $0.width == 200 && $0.quarters.first == red })
            }
        }
    }

    // MARK: Mach port accounting

    /// 10,000 frames through one pool: frames are announced as lines, no port moves per frame, so
    /// the number of Mach port names must not grow in the client or in the host.
    @Test(.timeLimit(.minutes(3))) func tenThousandFramesDoNotLeakPortRights() async throws {
        try await withLoadedHost(extra: ["--log-ports-every", "500"], width: 64, height: 64, fps: 240,
                                 configure: { $0.standardErrorFile = URL(fileURLWithPath: "/dev/null") }) { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 10) { client.statistics.framesReceived >= 500 })
            let clientBefore = PortCounts.current()
            let start = client.statistics.framesReceived
            #expect(await TestSupport.waitUntil(timeout: 150) { client.statistics.framesReceived >= start + 10_000 })
            let clientAfter = PortCounts.current()
            let statistics = client.statistics
            #expect(statistics.framesReceived >= start + 10_000)
            // Must not grow. A count that fell is not a leak: other tests of this process (they run
            // in parallel) let go of their ports meanwhile (seen in increment 6: 98 -> 87, 13 fewer).
            #expect(clientAfter.total - clientBefore.total <= 8, "client before: \(clientBefore), after: \(clientAfter)")

            // The host reports its own count every 500 frames.
            let totals = recorder.logs.compactMap { line -> Int? in
                guard line.hasPrefix("ports "), let range = line.range(of: "total=") else { return nil }
                return Int(line[range.upperBound...])
            }
            #expect(totals.count >= 20, "host port reports: \(totals.count)")
            if let first = totals.first, let last = totals.last {
                #expect(abs(last - first) <= 2, "host port names went from \(first) to \(last): \(totals)")
            }
            print("port accounting over \(statistics.framesReceived - start) frames: client \(clientBefore.total) -> \(clientAfter.total), host \(totals.first ?? -1) -> \(totals.last ?? -1)")
        }
    }

    /// Ports do move at every resize (a new pool). 60 resizes must not accumulate rights either.
    @Test func resizingDoesNotLeakPortRights() async throws {
        try await withLoadedHost(extra: ["--log-ports-every", "1"], width: 64, height: 64, fps: 120,
                                 configure: { $0.standardErrorFile = URL(fileURLWithPath: "/dev/null") }) { client, recorder, _, _ in
            func resizeRound(_ index: Int) async throws {
                _ = try await client.resize(width: 64 + (index % 2) * 16, height: 64)
            }
            for index in 0..<5 { try await resizeRound(index) }
            #expect(await TestSupport.waitUntil(timeout: 5) { !recorder.logs.isEmpty })
            try await Task.sleep(nanoseconds: 200_000_000)
            let clientBefore = PortCounts.current()
            let hostBefore = recorder.logs.last
            for index in 5..<65 { try await resizeRound(index) }
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            try await Task.sleep(nanoseconds: 200_000_000)
            let clientAfter = PortCounts.current()
            let hostAfter = recorder.logs.last
            func total(_ line: String?) -> Int? {
                guard let line, let range = line.range(of: "total=") else { return nil }
                return Int(line[range.upperBound...])
            }
            #expect(abs(clientAfter.total - clientBefore.total) <= 8, "client before: \(clientBefore), after: \(clientAfter)")
            let before = try #require(total(hostBefore)), after = try #require(total(hostAfter))
            #expect(abs(after - before) <= 2, "host port names went from \(before) to \(after)")
            #expect(recorder.frames.last?.quarters == [red, green, blue, white])
            print("port accounting over 60 resizes: client \(clientBefore.total) -> \(clientAfter.total), host \(before) -> \(after)")
        }
    }
}

/// A counter that frame handlers and tests share.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
