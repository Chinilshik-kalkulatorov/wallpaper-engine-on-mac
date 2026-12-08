import Foundation
import SceneHostKit
import Testing

/// What a scene must not be able to do to the host, and what the host does when an item is
/// damaged in a way the engine does not catch. Each test is the regression test of one finding
/// of the review of 2026-11-18 (NOTES.md, section 7).
extension WMHostTests {

    /// The highest physical footprint the host process ever had, in MB, as the kernel recorded
    /// it (`ri_lifetime_max_phys_footprint`): nothing between two readings is missed.
    private func peakFootprintMB(_ pid: Int32) -> Int {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? Int(info.ri_lifetime_max_phys_footprint >> 20) : -1
    }

    private func footprintMB(_ pid: Int32) -> Int {
        Int((ProcessMetrics.usage(pid: pid)?.physicalFootprint ?? 0) >> 20)
    }

    // MARK: Scripts and memory

    /// A script that reaches the script runtime's memory limit on every call. The runtime throws
    /// "out of memory", the engine's script library catches it, and the unpatched engine called
    /// the script again on every frame: each call filled the script heap first, and the host went
    /// to 3 GB and more of physical footprint within seconds (review: 3364 to 3545 MB; here it
    /// passed 1500 MB within 1.3 s). With engine patch 0005 three such calls in a row switch the
    /// script off, and with patch 0006 what the calls took is returned at once.
    @Test func aScriptThatRunsOutOfMemoryOnEveryCallIsSwitchedOff() async throws {
        try await withWMHost(points: [(320, 50)]) { session in
            let item = try WMSupport.scripted("export function update(value){ var a = new Array(1e9).fill(1); return 0.5; }",
                                              in: session.scratch, as: "wm-fill-1e9")
            var parameters = session.parameters("dg-synthetic", width: 640, height: 360)
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            let pid = try #require(session.client.hostPID)
            let recorder = session.recorder
            let log = session.logFile
            #expect(await WMSupport.waitUntil(timeout: 6) { WMSupport.text(of: log).contains("is switched off") },
                    "the script is switched off: \(recorder.logs) \(loaded.issues)")
            #expect(session.hostLog.contains("out of memory"), "the engine said why")
            try await Task.sleep(nanoseconds: 4_000_000_000)
            let footprint = (peak: peakFootprintMB(pid), last: footprintMB(pid))
            #expect(footprint.peak > 0 && footprint.peak < 400, "the highest footprint the host ever had: \(footprint.peak) MB")
            #expect(footprint.last < 160, "footprint four seconds later: \(footprint.last) MB (a plain scene of this size has about 60)")
            #expect(recorder.exit == nil, "\(String(describing: recorder.exit))")
            // The scene goes on, at its rate, with the right picture.
            let started = Date()
            let frames = try await session.frames(45)
            #expect(Date().timeIntervalSince(started) < 2.5, "45 frames at 30 per second")
            for sample in SyntheticScene.awayFromWrap(frames) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 320, y: 50, time: sample.time, width: 640, height: 360), tolerance: 2), "\(sample.pixels[0])")
            }
            print("MEASURED outOfMemoryScript: highest footprint \(footprint.peak) MB, four seconds after the script was switched off \(footprint.last) MB")
        }
    }

    /// Scripts that do nothing wrong and allocate on every frame: a million-element array, a
    /// local array of 300,000 numbers, a typed array of 16 MB. Before engine patch 0006 the first
    /// took the host to 700 to 1010 MB and the second to 290 to 325 MB (the freed blocks stayed,
    /// dirty, in the allocator's cache); a plain scene of this size has about 60 MB.
    @Test(arguments: [
        ("wm-fill-1e6", "export function update(value){ var a = new Array(1000000).fill(0); return 0.5; }"),
        ("wm-push-3e5", "export function update(value){ var a = []; for (var i = 0; i < 300000; i++) a.push(i); return 0.5; }"),
        ("wm-typed-2e6", "export function update(value){ var a = new Float64Array(2000000); a[5] = 1; return 0.5; }"),
    ])
    func anOrdinaryScriptThatAllocatesOnEveryFrameDoesNotInflateTheHost(name: String, script: String) async throws {
        try await withWMHost(points: [(160, 270)]) { session in
            let item = try WMSupport.scripted(script, in: session.scratch, as: name)
            var parameters = session.parameters("dg-synthetic", width: 640, height: 360)
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
            let pid = try #require(session.client.hostPID)
            let recorder = session.recorder
            try await Task.sleep(nanoseconds: 6_000_000_000)
            let footprint = (peak: peakFootprintMB(pid), last: footprintMB(pid))
            #expect(footprint.peak > 0 && footprint.peak < 250, "\(name): the highest footprint in 6 s: \(footprint.peak) MB")
            #expect(recorder.exit == nil, "\(String(describing: recorder.exit))")
            // The script still runs (it was not switched off): the tile has the alpha it returns.
            let sample = try #require(try await session.frames(3).last)
            #expect(abs(Int(sample.pixels[0].red) - 159) <= 2 && abs(Int(sample.pixels[0].green) - 159) <= 2, "\(name): the tile at half alpha: \(sample.pixels[0])")
            let frames = recorder.frames
            #expect(frames > 150, "\(name): \(frames) frames in 6 s at 30 per second")
            #expect(!session.hostLog.contains("is switched off"), "\(name): \(session.hostLog.suffix(800))")
            print("MEASURED ordinaryScript \(name): highest footprint \(footprint.peak) MB, at the end \(footprint.last) MB, \(frames) frames in 6 s")
        }
    }

    // MARK: Scripts and time

    /// The engine's time limit for a script call is an interrupt that the script runtime asks
    /// for between bytecodes, and only every few thousand of them. A call that spends its time
    /// inside built-in functions is never interrupted: unpatched, `dg-runaway` (the shared
    /// fixture, a megabyte string per loop round until the memory limit) and a single
    /// `new Array(1e8).join('')` ran on every frame for ever, the host at a full core and one
    /// frame every one or two seconds. With engine patch 0005 a call that used more processor
    /// time than its limit, or ran out of memory, is a strike, and three in a row switch the
    /// script off.
    @Test(arguments: ["dg-runaway", "wm-join-1e8"])
    func aScriptThatIsSlowInsideBuiltInCallsIsSwitchedOff(name: String) async throws {
        try await withWMHost(points: [Self.backdropPoint], configure: { $0.hangTimeout = 4 }) { session in
            var parameters = session.parameters("dg-runaway")
            if name != "dg-runaway" {
                parameters.item = try WMSupport.scripted("export function update(value){ new Array(100000000).join(''); return 0.5; }",
                                                         in: session.scratch, as: name).path
            }
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            let recorder = session.recorder
            let logFile = session.logFile
            #expect(await WMSupport.waitUntil(timeout: 25) { WMSupport.text(of: logFile).contains("is switched off") },
                    "\(name): the script is switched off; client log: \(recorder.logs)")
            let log = session.hostLog
            #expect(log.contains("out of memory") || log.contains("of processor time, past its limit of 50 ms"), "\(name): the engine said why: \(log.suffix(1500))")
            #expect(recorder.logs.contains { $0.contains("is switched off") }, "\(name): the client is told: \(recorder.logs)")
            #expect(recorder.exit == nil, "\(name): \(String(describing: recorder.exit))")
            // From here on the scene plays at its rate. (Half a second on: the frame that was
            // held up by the last slow call is out by then.)
            try await Task.sleep(nanoseconds: 500_000_000)
            let started = Date()
            let frames = try await session.frames(60)
            #expect(Date().timeIntervalSince(started) < 3.5, "\(name): 60 frames at 30 per second took \(Date().timeIntervalSince(started)) s")
            let gaps = zip(frames, frames.dropFirst()).map { $1.time - $0.time }
            #expect((gaps.max() ?? 0) < 0.25, "\(name): the longest gap between two frames afterwards: \(gaps.max() ?? 0) s")
            for sample in SyntheticScene.awayFromWrap(frames) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1), "\(sample.pixels[0])")
            }
            // And the host answers.
            try await session.client.pause()
            try await session.client.resume()
        }
    }

    /// A scene that stays far below its frame rate without breaking any limit of the engine
    /// (each call of the script takes 25 ms; asked are 240 frames per second). The host does not
    /// judge that; it tells the client.
    @Test func aSceneFarBelowItsFrameRateIsReportedToTheClient() async throws {
        try await withWMHost { session in
            let item = try WMSupport.scripted("export function update(value){ var t = Date.now(); while (Date.now() - t < 25) {} return 0.5; }",
                                              in: session.scratch, as: "wm-slow")
            var parameters = session.parameters("dg-synthetic", width: 320, height: 180, fps: 240)
            parameters.item = item.path
            #expect(try await session.client.load(parameters).ok)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 14) { recorder.logs.contains { $0.contains("frames per second of the 240 asked") } },
                    "\(recorder.logs)")
            #expect(recorder.exit == nil)
            #expect(!session.hostLog.contains("is switched off"), "25 ms is inside the engine's limit")
        }
    }

    // MARK: The load time limit

    /// `dg-synthetic` whose script sits in one built-in call at its top level (`join` over
    /// `rounds` empty elements: about 17 ms per million on this Mac).
    private func slowStart(_ rounds: Int, in session: WMSession, as name: String) throws -> LoadParameters {
        var parameters = session.parameters("dg-synthetic")
        parameters.item = try WMSupport.scripted("new Array(\(rounds)).join('');\nexport function update(value){ return 0.5; }",
                                                 in: session.scratch, as: name).path
        return parameters
    }

    /// The time limit of a load bounds the answer. Nothing can make the engine stop while a
    /// script is inside a built-in call, and the engine starts a scene's scripts twice during a
    /// load: in its parse-only probe and in the load itself. The failed reply comes at the limit
    /// all the same; the host waits for the engine afterwards and then serves the next request.
    /// Before, the reply came when the engine was done with everything (review: 13.5 s with a
    /// limit of 3 s).
    ///
    /// Two limits, to meet both places where a load can be late: 0.5 s ends it inside the probe,
    /// three quarters of what the whole load takes ends it inside the engine's own load.
    @Test func theLoadTimeLimitBoundsTheAnswerNotTheEngine() async throws {
        // How long this load really takes on this machine now, with no limit in the way.
        var needed = 0.0
        try await withWMHost { plain in
            let started = Date()
            let loaded = try await plain.client.load(try slowStart(150_000_000, in: plain, as: "wm-top-join"))
            needed = Date().timeIntervalSince(started)
            #expect(loaded.ok)
            #expect(loaded.issues.contains { $0.kind == "script" && $0.message.contains("of processor time, past its limit of 250 ms") },
                    "the slow start is reported: \(loaded.issues)")
        }
        try #require(needed > 2.5, "the script start is too quick on this machine (\(needed) s for the whole load) to show anything")

        for (limit, place) in [(0.5, "its parse"), (needed * 0.75, "the load")] {
            let limitText = String(format: "%.2f", limit)
            try await withWMHost(arguments: ["--load-timeout", limitText, "--stop-timeout", "120"]) { session in
                let parameters = try slowStart(150_000_000, in: session, as: "wm-top-join")
                let started = Date()
                let text = await session.failure(parameters)
                let answered = Date().timeIntervalSince(started)
                #expect(text.contains("within \(limitText)") || text.contains("within \(Double(limitText) ?? 0)"), "limit \(limitText) s: \(text)")
                #expect(answered < limit + 0.6, "limit \(limitText) s (expected to run out in \(place)): answered after \(answered) s; the whole load takes \(needed) s")
                #expect(session.recorder.exit == nil)
                // The next request waits for the engine to come back, and is served.
                let loaded = try await session.client.load(session.parameters("dg-synthetic"))
                #expect(loaded.ok)
                let frames = try await session.frames(3)
                #expect(frames.count >= 3)
                print("MEASURED loadTimeLimit \(limitText) s: answered after \(answered) s with \"\(text)\"; the whole load takes \(needed) s")
            }
        }
    }

    /// An engine that does not come back within `--stop-timeout` ends the host: a fatal error
    /// with the reason, exit status 1, and the temporary directory gone. The failed load was
    /// answered before that.
    @Test func anEngineThatDoesNotComeBackEndsTheHostWithAReason() async throws {
        try await withWMHost(arguments: ["--load-timeout", "0.5", "--stop-timeout", "1"]) { session in
            let parameters = try slowStart(2_000_000_000, in: session, as: "wm-top-join-long")
            let pid = try #require(session.client.hostPID)
            let started = Date()
            let text = await session.failure(parameters)
            let answered = Date().timeIntervalSince(started)
            #expect(text.contains("within 0.5 s"), "the load is answered first: \(text)")
            #expect(answered < 1.1, "answered after \(answered) s")
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 6) { recorder.exit != nil }, "the host ends")
            guard case .fatalError(let reason) = recorder.exit else {
                Issue.record("expected a fatal error, got \(String(describing: recorder.exit))")
                return
            }
            #expect(reason.contains("within 1 s") && reason.contains("cannot be interrupted"), "\(reason)")
            #expect(Date().timeIntervalSince(started) < 4, "one second after the answer, not when the script is done")
            #expect(await WMSupport.waitUntil(timeout: 3) { WMSupport.processIsGone(pid) })
            #expect(!FileManager.default.fileExists(atPath: session.cache.appendingPathComponent("tmp-\(pid)").path))
        }
    }

    /// The same limit for a scene that is running: its script goes into a built-in call that
    /// does not return (from its fourth call on), and the client unloads. The engine's shutdown
    /// joins the thread that is inside the script; after `--stop-timeout` the host says so and
    /// leaves.
    @Test func aSceneThatCannotBeStoppedEndsTheHostWithAReason() async throws {
        try await withWMHost(arguments: ["--stop-timeout", "1"], configure: { $0.hangTimeout = 30 }) { session in
            let script = "var calls = 0;\nexport function update(value){ calls += 1; if (calls > 3) new Array(2000000000).join(''); return 0.5; }"
            var parameters = session.parameters("dg-synthetic")
            parameters.item = try WMSupport.scripted(script, in: session.scratch, as: "wm-late-join").path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok)
            let pid = try #require(session.client.hostPID)
            try await Task.sleep(nanoseconds: 700_000_000)
            let started = Date()
            do {
                try await session.client.unload()
                Issue.record("the unload cannot succeed while the script holds the engine")
            } catch {
                // The request ends with the host.
            }
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 6) { recorder.exit != nil }, "the host ends")
            guard case .fatalError(let reason) = recorder.exit else {
                Issue.record("expected a fatal error, got \(String(describing: recorder.exit))")
                return
            }
            #expect(reason.contains("did not stop the scene within 1 s"), "\(reason)")
            #expect(Date().timeIntervalSince(started) < 4)
            #expect(await WMSupport.waitUntil(timeout: 3) { WMSupport.processIsGone(pid) })
        }
    }

    // MARK: The footprint budget

    /// The host's own limit on its footprint: above it for three seconds, the scene is given up
    /// with a fatal error that says so. (A budget of 4 MB, which any scene exceeds.)
    @Test func aHostAboveItsFootprintBudgetGivesTheSceneUp() async throws {
        try await withWMHost(arguments: ["--footprint-budget", "4"]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic", width: 640, height: 360))
            #expect(loaded.ok)
            let pid = try #require(session.client.hostPID)
            let started = Date()
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 10) { recorder.exit != nil }, "the host ends")
            let seconds = Date().timeIntervalSince(started)
            #expect(seconds > 2.5 && seconds < 6, "after the three seconds of grace: \(seconds) s")
            guard case .fatalError(let reason) = recorder.exit else {
                Issue.record("expected a fatal error, got \(String(describing: recorder.exit))")
                return
            }
            #expect(reason.contains("more than its budget of 4 MB"), "\(reason)")
            #expect(recorder.frames > 60, "it played until then: \(recorder.frames) frames")
            #expect(await WMSupport.waitUntil(timeout: 3) { WMSupport.processIsGone(pid) })
            #expect(!FileManager.default.fileExists(atPath: session.cache.appendingPathComponent("tmp-\(pid)").path))
        }
        // The same scene with the default budget (1024 MB) plays on: every other test shows it.
        // With the budget switched off the option is accepted.
        try await withWMHost(arguments: ["--footprint-budget", "0"]) { session in
            let loaded = try await session.client.load(session.parameters("dg-synthetic", width: 640, height: 360))
            #expect(loaded.ok)
            let frames = try await session.frames(100, timeout: 8)
            #expect(frames.count >= 100)
        }
    }

    // MARK: Damaged items

    /// One layer whose texture is missing. Until increment 10 this engine's renderer gave the
    /// whole scene up and the load failed; since engine patch 0022 the scene is drawn without the
    /// picture (its slot reads transparent black), as the mirage host draws it, and the texture is
    /// named once: a `texture` issue of that object, not "material not found" (the material is
    /// there), and not a second time in the renderer's words.
    @Test func aMissingTextureIsNamedOnceAndTheSceneIsDrawnWithoutIt() async throws {
        try await withWMHost { session in
            let item = try WMSupport.variant(of: "dg-synthetic", in: session.scratch, as: "wm-missing-texture") { scene in
                var objects = try #require(scene["objects"] as? [[String: Any]])
                objects.append(["id": 30, "name": "clip", "image": "models/dg_video.json", "origin": "960 540 0",
                                "scale": "1 1 1", "angles": "0 0 0", "size": "320 180"])
                scene["objects"] = objects
            }
            let video = WMSupport.fixture("dg-video")
            for file in ["models/dg_video.json", "materials/dg_video.json", "shaders/dg_video.frag", "shaders/dg_video.vert"] {
                try FileManager.default.copyItem(at: video.appendingPathComponent(file), to: item.appendingPathComponent(file))
            }
            var parameters = session.parameters("dg-synthetic")
            parameters.item = item.path
            let missing = try await session.client.load(parameters)
            #expect(missing.ok && missing.drawableObjects == 3 && missing.layersBuilt == 3, "\(missing)")
            #expect(missing.issues == [LoadIssue(kind: "texture", object: 30, message: "texture not found: materials/dg_video.tex (and no picture file of that name)")],
                    "\(missing.issues)")
            #expect(missing.unresolved.contains("materials/dg_video"), "\(missing.unresolved)")
            #expect(try await session.frames(3).count >= 3)
            #expect(session.recorder.exit == nil)
            // With the texture in place the same item plays, all three layers, without an issue.
            try FileManager.default.copyItem(at: video.appendingPathComponent("materials/dg_video.tex"), to: item.appendingPathComponent("materials/dg_video.tex"))
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.drawableObjects == 3 && loaded.layersBuilt == 3 && loaded.issues.isEmpty, "\(loaded)")
        }
    }

    /// A scene file whose authored size is damaged. The engine parses it, counts every object as
    /// built and draws its clear colour (or two flat colours for 0 x 0); that was reported as a
    /// success. An authored size the scene does not state at all ("auto") is fine.
    @Test func aDamagedAuthoredSizeIsAFailedLoad() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
            func item(_ name: String, _ projection: [String: Any]) throws -> LoadParameters {
                let item = try WMSupport.variant(of: "dg-synthetic", in: session.scratch, as: name) { scene in
                    var general = try #require(scene["general"] as? [String: Any])
                    general["orthogonalprojection"] = projection
                    scene["general"] = general
                }
                var parameters = session.parameters("dg-synthetic")
                parameters.item = item.path
                return parameters
            }
            for (name, width, height) in [("negative", -1280, -720), ("huge", 2_000_000_000, 2_000_000_000), ("zero", 0, 0), ("half", 1280, 0)] {
                let text = await session.failure(try item("wm-size-\(name)", ["width": width, "height": height]))
                #expect(text.contains("authored size") && text.contains("is not usable"), "\(name): \(text)")
            }
            #expect(session.recorder.exit == nil)
            let loaded = try await session.client.load(try item("wm-size-auto", ["auto": true]))
            #expect(loaded.ok && (loaded.sceneWidth ?? 0) > 0 && (loaded.sceneHeight ?? 0) > 0, "\(loaded)")
            #expect(try await session.frames(3).count >= 3)
        }
    }

    // MARK: Protocol details

    /// `generation` grows by one with every pool the host announces. A load that fails after its
    /// pool was made (dg-missing fails in the engine) announces none and takes no number: before,
    /// the numbers went 13, 15.
    @Test func generationNumbersHaveNoGaps() async throws {
        final class Seen: @unchecked Sendable {
            let lock = NSLock()
            var generations: [Int] = []
        }
        let seen = Seen()
        try await withWMHost { session in
            session.client.onFrame = { frame in
                seen.lock.withLock { if seen.generations.last != frame.generation { seen.generations.append(frame.generation) } }
            }
            @Sendable func pools() -> Int { seen.lock.withLock { seen.generations.count } }
            var expected = 0
            /// Waits until frames of one more pool have arrived.
            func nextPool(_ what: String) async {
                expected += 1
                let wanted = expected
                let arrived = await WMSupport.waitUntil(timeout: 10) { pools() >= wanted }
                #expect(arrived, "\(what): frames of pool \(wanted)")
            }
            for round in 1...3 {
                try await session.client.load(session.parameters("dg-synthetic", width: 320, height: 180))
                await nextPool("round \(round), first load")
                let failure = await session.failure(session.parameters("dg-missing", width: 320, height: 180))
                #expect(failure.contains("produced nothing"), "\(failure)")
                try await session.client.load(session.parameters("dg-corners", width: 320, height: 180))
                await nextPool("round \(round), second load")
                _ = try await session.client.resize(width: 336, height: 192)
                await nextPool("round \(round), resize")
            }
        }
        let generations = seen.lock.withLock { seen.generations }
        #expect(generations == Array(1...9), "nine pools were announced and three loads failed in between: \(generations)")
    }

    /// A start value for the scene clock that no clock can hold is refused before the load
    /// starts. Unrefused, the largest doubles made the host write frame lines with `"time":null`,
    /// which is not a valid `frame` event.
    @Test func anAbsurdStartTimeIsRefusedBeforeTheLoadStarts() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
            try await session.client.load(session.parameters("dg-synthetic"))
            for time in [1e15, 1_000_000_001] {
                var parameters = session.parameters("dg-synthetic")
                parameters.startTime = time
                let text = await session.failure(parameters)
                #expect(text.contains("start time") && text.contains("above the limit of 1000000000 s"), "\(time): \(text)")
            }
            // Refused before it starts: the loaded scene plays on.
            var frames = try await session.frames(3)
            #expect(frames.count >= 3)
            // The limit itself is accepted, and the clock still moves there.
            var parameters = session.parameters("dg-synthetic")
            parameters.startTime = 1_000_000_000
            try await session.client.load(parameters)
            frames = try await session.frames(10)
            let first = try #require(frames.first), last = try #require(frames.last)
            #expect(first.time >= 1_000_000_000 && last.time > first.time, "the clock moves: \(frames.map(\.time))")
            #expect(session.recorder.exit == nil)
        }

        // The largest doubles do not get through SceneHostClient as they are (its encoder rounds
        // to microseconds), so this one is sent as a raw line.
        let process = Process()
        process.executableURL = WMSupport.host
        process.arguments = ["--surface-transport", "global-id"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let item = WMSupport.fixture("dg-synthetic").path
        let lines = [
            #"{"seq":1,"type":"load","item":"\#(item)","assets":null,"width":320,"height":180,"fps":30,"cacheDir":null,"storageDir":null,"time":1.7e308}"#,
            #"{"seq":2,"type":"quit"}"#,
        ]
        input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(!text.contains("\"time\":null"), "no line with a clock that is not a number")
        var refused = false
        for line in text.split(separator: "\n") {
            let event = try? ProtocolCodec.decodeEvent(String(line))
            #expect(event != nil, "every line is a valid event: \(line)")
            if case .loaded(let loaded) = event {
                refused = !loaded.ok && (loaded.error?.contains("above the limit of 1000000000 s") ?? false)
            }
        }
        #expect(refused, "\(text)")
    }

    // MARK: Signals

    /// SIGTERM, SIGINT and SIGHUP end the host by the signal, and its temporary directory (with
    /// the copy of a packaged video in it) is removed first.
    @Test(arguments: [SIGTERM, SIGINT, SIGHUP])
    func aSignalEndsTheHostAndRemovesItsTemporaryDirectory(number: Int32) async throws {
        try await withWMHost { session in
            try await session.client.load(session.parameters("wm-pkgvideo", width: 640, height: 360))
            let pid = try #require(session.client.hostPID)
            let temporary = session.cache.appendingPathComponent("tmp-\(pid)")
            let copies = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
            #expect(copies.contains { $0.hasPrefix("wallpaper-machine-video-") }, "the engine's copy of the clip: \(copies)")
            kill(pid, number)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.exit != nil }, "signal \(number) ends the host")
            #expect(recorder.exit == .crashed(signal: number), "ended by the signal itself: \(String(describing: recorder.exit))")
            #expect(!FileManager.default.fileExists(atPath: temporary.path), "signal \(number): the temporary directory is gone")
        }
    }
}
