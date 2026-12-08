import Foundation
import SceneHostKit
import Testing

/// Where this engine and the mirage engine give different results on the shared fixtures. Each
/// test states this engine's behaviour as measured, and what the mirage host does instead. Which
/// of the two matches Wallpaper Engine is not known until real scenes are compared.
extension WMHostTests {

    // MARK: Load reports

    /// mirage leaves the tile out (2 drawable, 1 built). This engine draws an object whose shader
    /// cannot be translated with a fallback shader, as an opaque dark red rectangle, counts it as
    /// built and says so in its log; the host turns that line into a `shader` issue.
    @Test func aShaderThatDoesNotCompileIsNamed() async throws {
        try await withWMHost(points: [Self.tilePoint, Self.backdropPoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-badshader"))
            #expect(loaded.ok, "the backdrop still draws")
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 2, "\(String(describing: loaded.drawableObjects)) \(String(describing: loaded.layersBuilt))")
            let shaderIssues = loaded.issues.filter { $0.kind == "shader" }
            #expect(shaderIssues.count == 1, "one issue per broken shader: \(loaded.issues)")
            let issue = try #require(shaderIssues.first)
            #expect(issue.message.contains("'dg_tile'") && issue.message.contains("fallback shader"), "\(issue.message)")
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(5)).last)
            #expect(sample.pixels[0] == PixelRGBA(128, 0, 0), "the fallback shader's colour where the tile is: \(sample.pixels[0])")
            #expect(sample.pixels[1].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1))
        }
    }

    /// The tile's model names a file that is not a material. Same counts as mirage (2 drawable,
    /// 1 built); mirage's engine writes no diagnostic, this one explains itself, so the issue has
    /// the kind `material` and the engine's words.
    @Test func anObjectThatWasNotBuiltIsAnIssue() async throws {
        try await withWMHost(points: [Self.tilePoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-notmaterial"))
            #expect(loaded.ok, "the backdrop still draws")
            #expect(loaded.drawableObjects == 2 && loaded.layersBuilt == 1)
            let issue = try #require(loaded.issues.first { $0.object == 20 }, "\(loaded.issues)")
            #expect(issue.kind == "material" && issue.message.contains("was not built"), "\(issue)")
            #expect(!loaded.issues.contains { $0.object == 10 }, "the backdrop was built: \(loaded.issues)")
            // Where the tile would be, the backdrop shows.
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(5)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 320, y: 540, time: sample.time), tolerance: 1))
        }
    }

    /// The tile's `"image"` is the number 123. mirage (with our change) counts it as a drawable
    /// object that failed (2 drawable, 1 built, a `model` issue for object 20). This engine does
    /// not take such an entry for an object at all and logs nothing; patch 0003 counts the
    /// ignored entries, so the host can at least say that there is one.
    @Test func anImageFieldThatIsNotAPathIsReported() async throws {
        try await withWMHost { session in
            let loaded = try await session.client.load(session.parameters("dg-badimage"))
            #expect(loaded.ok, "the backdrop still draws")
            #expect(loaded.drawableObjects == 1 && loaded.layersBuilt == 1)
            #expect(loaded.issues.count == 1 && loaded.issues.first?.kind == "other", "\(loaded.issues)")
            #expect(loaded.issues.first?.message.hasPrefix("1 entry of the scene's object list ignored") == true, "\(loaded.issues)")
        }
    }

    // MARK: Shader arithmetic

    /// `dg-repair` (the fixture of the engine audits): its backdrop shader computes
    /// `(g_Time * 4.0) % 2.0`. This engine takes that as a real floating-point remainder, so the
    /// value rises from 0 to 1 over a quarter second and stays at 1 for the next quarter. mirage
    /// casts both sides to integers (its repair of HLSL-style shaders), which gives only 0 or 1.
    @Test func floatModuloIsARealRemainder() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-repair"))
            #expect(loaded.ok && loaded.layersBuilt == 2, "\(loaded.issues)")
            let samples = try await session.frames(45)          // one and a half seconds: three periods
            var between = 0
            for sample in samples {
                let remainder = (sample.time * 4).truncatingRemainder(dividingBy: 2)
                // Right at the jump from 2 back to 0 one frame of clock rounding decides the value.
                if remainder < 0.03 || remainder > 1.97 { continue }
                // lerp(vec3(u, v, 0.25), saturate(m), 0.25) at u = 640.5 / 1280.
                let expected = SyntheticScene.channel(0.75 * (640.5 / 1280) + 0.25 * min(remainder, 1))
                #expect(abs(Int(sample.pixels[0].red) - Int(expected)) <= 2, "at \(sample.time) s: red \(sample.pixels[0].red), computed \(expected)")
                if remainder > 0.1 && remainder < 0.9 { between += 1 }
            }
            #expect(between >= 6, "frames on the rising part of the sawtooth: \(between)")
            let reds = Set(samples.map { $0.pixels[0].red })
            #expect(reds.count > 4, "an integer modulo would give two values, this gave \(reds.count)")
        }
    }

    // MARK: Video

    /// `dg-video`: a 64x64 H.264 clip in a TEX container on an image layer whose size is
    /// 1280x720. This engine stretches the clip over the layer's rectangle; mirage draws it at
    /// its own 64x64 pixels in the middle. Pausing stops the decoder in both.
    @Test func aVideoTextureFillsItsLayerAndStopsWhenPaused() async throws {
        // Points all over a 640x416 output; mirage's picture is black outside the 32x32 middle.
        let points = [(60, 60), (580, 60), (60, 350), (580, 350), (320, 208), (200, 120), (450, 300)]
        try await withWMHost(points: points) { session in
            let loaded = try await session.client.load(session.parameters("dg-video", width: 640, height: 416))
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded.issues)")

            _ = try await session.frames(10)
            let running = try await session.frames(30)
            let first = try #require(running.first), last = try #require(running.last)
            #expect(last.pixels.filter { $0 != PixelRGBA(0, 0, 0) }.count >= 5, "the clip covers the whole layer: \(last.pixels)")
            #expect(Set(running.map { $0.pixels.map(\.description).joined() }).count >= 5, "the video plays: \(first.pixels) then \(last.pixels)")

            try await session.client.pause()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            session.recorder.clear()
            let pid = try #require(session.client.hostPID)
            let before = try #require(ProcessMetrics.usage(pid: pid))
            let start = Date()
            try await Task.sleep(nanoseconds: 4_000_000_000)
            let after = try #require(ProcessMetrics.usage(pid: pid))
            let seconds = Date().timeIntervalSince(start)
            let wakeups = Double(after.idleWakeups - before.idleWakeups) / seconds
            #expect(wakeups < 8, "wake-ups per second of the paused host: \(wakeups)")
            let cpu = after.cpuSeconds - before.cpuSeconds
            #expect(cpu < 0.04, "CPU time of the paused host over \(seconds) s: \(cpu) s")
            #expect(session.recorder.samples.isEmpty, "no frame while paused")

            try await session.client.resume()
            _ = try await session.frames(5)
            let resumed = try await session.frames(30)
            #expect(Set(resumed.map { $0.pixels.map(\.description).joined() }).count >= 5, "the video plays after resume")
            #expect(session.recorder.exit == nil)
        }
    }

    // MARK: Pointer

    /// `dg-parallax` has `cameraparallaxdelay: 30`. mirage follows the pointer at once. In this
    /// engine the easing step is `(1 - delay / 3) * 10 * frame time`, which is negative for a
    /// delay above 3 and is clamped to zero: the pointer moves nothing. The request is still
    /// accepted.
    @Test func aParallaxDelayAboveThreeHoldsTheCameraStill() async throws {
        try await withWMHost(points: [(135, 540), (505, 540), (320, 540)]) { session in
            try await session.client.load(session.parameters("dg-parallax"))
            try await session.client.pointerAndWait(x: 0.5, y: 0.5)
            let rest = try #require(try await session.frames(8).last)
            try await session.client.pointerAndWait(x: 1, y: 0.5, buttons: 1)
            let moved = try #require(try await session.frames(8).last)
            #expect(zip(rest.pixels, moved.pixels).allSatisfy { abs(Int($0.red) - Int($1.red)) <= 1 && abs(Int($0.green) - Int($1.green)) <= 1 },
                    "the picture stands still: \(rest.pixels) then \(moved.pixels)")
        }
    }

    /// `wm-parallax0` is `dg-parallax` with delay 0, where this engine does follow the pointer.
    /// The tile has parallax depth 1 and covers x 120..<520, y 420..<660 as authored; in this
    /// engine it rests 32 pixels to the left and 18 down from there (a displacement mirage does
    /// not have), and the pointer moves it by about a twentieth of the scene size in each direction.
    @Test func thePointerMovesAParallaxLayer() async throws {
        // Two points just inside the tile's left and right edge at rest, and one in its middle.
        try await withWMHost(points: [(95, 520), (480, 520), (290, 520)]) { session in
            try await session.client.load(session.parameters("wm-parallax0"))
            func onTile(_ pixel: PixelRGBA) -> Bool { pixel.red > 120 }      // half orange over a backdrop whose red is below 100 here
            try await session.client.pointerAndWait(x: 0.5, y: 0.5)
            var sample = try #require(try await session.frames(10).last)
            #expect(sample.pixels.allSatisfy(onTile), "at rest all three points are on the tile: \(sample.pixels)")

            // Pointer at the right edge: the picture moves left, off the right-hand point.
            try await session.client.pointerAndWait(x: 1, y: 0.5)
            sample = try #require(try await session.frames(10).last)
            #expect(onTile(sample.pixels[0]) && !onTile(sample.pixels[1]) && onTile(sample.pixels[2]), "pointer right: \(sample.pixels)")

            // Pointer at the left edge: the picture moves right, off the left-hand point.
            try await session.client.pointerAndWait(x: 0, y: 0.5)
            sample = try #require(try await session.frames(10).last)
            #expect(!onTile(sample.pixels[0]) && onTile(sample.pixels[1]) && onTile(sample.pixels[2]), "pointer left: \(sample.pixels)")

            try await session.client.pointerAndWait(x: 0.5, y: 0.5, buttons: 5)
            sample = try #require(try await session.frames(10).last)
            #expect(sample.pixels.allSatisfy(onTile), "and back: \(sample.pixels)")
            // Coordinates outside 0...1 are clamped, not refused.
            try await session.client.pointerAndWait(x: 7, y: -3)
            #expect(session.recorder.exit == nil)
        }
    }

    // MARK: Scripts

    /// `wm-storage`: a script that counts its loads with `localStorage.get` and `set`, the
    /// interface Wallpaper Engine documents and this engine has. Two files in the storage
    /// directory, nothing anywhere else, and the second run shows in the picture.
    @Test func scriptStorageGoesToTheDirectoryTheClientNamed() async throws {
        let scratch = try WMSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let storage = scratch.appendingPathComponent("storage")

        for run in 1...2 {
            try await withWMHost(points: [Self.tilePoint]) { session in
                var parameters = session.parameters("wm-storage")
                parameters.storageDirectory = storage.path
                let loaded = try await session.client.load(parameters)
                #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
                let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(8)).last)
                // The script returns alpha 0.5 on the first run and 0.25 on later ones.
                let expected = SyntheticScene.tile(x: 320, y: 540, time: sample.time, alpha: run == 1 ? 0.5 : 0.25)
                #expect(sample.pixels[0].isClose(to: expected, tolerance: 1), "run \(run): \(sample.pixels[0]) / \(expected)")

                // The script also calls engine.openUserShortcut for the property `dg_shortcut`.
                // The host says so and does nothing else: in the load's notes or in the log,
                // whichever side of the end of the load the script's first call fell on.
                let recorder = session.recorder
                @Sendable func refused(_ text: String) -> Bool { text.contains("user shortcut of property \"dg_shortcut\"") && text.contains("never does that") }
                #expect(await WMSupport.waitUntil(timeout: 5) { loaded.diagnostics.contains(where: refused) || recorder.logs.contains(where: refused) },
                        "\(recorder.logs) \(loaded.diagnostics)")
            }
            let screen = try JSONSerialization.jsonObject(with: Data(contentsOf: storage.appendingPathComponent("screen-0.json"))) as? [String: Any]
            #expect((screen?["entries"] as? [String: String]) == ["dg_runs": "\(run)"], "after run \(run): \(String(describing: screen))")
            let global = try JSONSerialization.jsonObject(with: Data(contentsOf: storage.appendingPathComponent("global.json"))) as? [String: Any]
            // The engine keeps every value as JSON text: the number 1 as "1", the string g1 as "\"g1\"".
            #expect((global?["entries"] as? [String: String]) == ["dg_global": "\"g\(run)\""], "after run \(run): \(String(describing: global))")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: storage.path).sorted() == ["global.json", "screen-0.json"])
    }

    /// `dg-storage` uses the browser's names, `localStorage.getItem` and `setItem`, which mirage
    /// accepts. This engine has `get` and `set` only: the script fails in its first call, the
    /// scene goes on drawing with the value the script would have changed, and the failure
    /// reaches the client as an issue of the load or as a log line (whichever side of the end of
    /// the load the first frame fell on).
    @Test func theBrowserNamesOfLocalStorageAreNotThere() async throws {
        try await withWMHost(points: [Self.backdropPoint]) { session in
            let loaded = try await session.client.load(session.parameters("dg-storage"))
            #expect(loaded.ok && loaded.layersBuilt == 2)
            let recorder = session.recorder
            let reported = await WMSupport.waitUntil(timeout: 5) {
                loaded.issues.contains { $0.kind == "script" && $0.message.contains("not a function") }
                    || recorder.logs.contains { $0.contains("script error") && $0.contains("not a function") }
            }
            #expect(reported, "issues \(loaded.issues), log \(recorder.logs)")
            let sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(5)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1), "the scene draws")
            #expect((try? FileManager.default.contentsOfDirectory(atPath: session.storage.path).filter { !$0.hasPrefix(".") }.isEmpty) ?? true,
                    "nothing was stored")
        }
    }

    /// `dg-loop`: a script that never returns from its thirteenth call. The mirage host hangs and
    /// is killed by the client. This engine interrupts a script call after 50 ms and switches the
    /// script off after three interruptions in a row: the scene keeps drawing, the host stays
    /// alive, and the client is told.
    @Test func anEndlessScriptLoopIsInterruptedAndTheSceneKeepsDrawing() async throws {
        try await withWMHost(points: [Self.backdropPoint, Self.tilePoint], configure: { $0.hangTimeout = 2 }) { session in
            let pid = try #require(session.client.hostPID)
            let loaded = try await session.client.load(session.parameters("dg-loop"))
            #expect(loaded.ok)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 10) { recorder.logs.contains { $0.contains("switched off") } }, "\(recorder.logs)")
            #expect(recorder.logs.contains { $0.contains("interrupted after 50 ms") }, "\(recorder.logs)")

            // Four more seconds, twice the hang limit of this client: frames keep coming.
            try await Task.sleep(nanoseconds: 4_000_000_000)
            #expect(recorder.exit == nil, "the host was not taken for hung: \(String(describing: recorder.exit))")
            #expect(!WMSupport.processIsGone(pid))
            let late = try await session.frames(20)
            #expect(try #require(late.first).number > 60, "long past the thirteenth call: frame \(late.first?.number ?? 0)")
            for sample in SyntheticScene.awayFromWrap(late) {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 640, y: 100, time: sample.time), tolerance: 1), "\(sample.pixels[0])")
            }
            // The three interrupted calls cost three frames of 50 ms each and no more.
            let gaps = zip(recorder.samples, recorder.samples.dropFirst()).map { $1.time - $0.time }
            #expect((gaps.max() ?? 0) < 0.2, "the longest gap between two frames: \(gaps.max() ?? 0) s")
            // And the host still answers.
            try await session.client.pause()
            try await session.client.resume()
        }
    }

    // MARK: What only a load can change

    /// `wm-reload`: the scene's `cameraparallaxamount` is bound to the property `parallaxamount`.
    /// This engine decides while it loads which passes follow the pointer, and holds such a
    /// property at the loaded value afterwards. It says so itself (patch 0003 passes its list of
    /// deferred properties on), the host names the property in its reply, and a load with the
    /// value in force shows it. The tile's colour, bound to `tilecolor`, changes at once.
    ///
    /// The tile has parallax depth 1. With the pointer in the middle it rests a quarter of the
    /// amount times the scene size to the left of and below its authored place in the picture
    /// (x 120..<520, y 420..<660): 32 and 18 pixels at amount 0.1, 320 and 180 pixels at amount 1
    /// (measured on pictures of both; mirage has no such displacement at rest).
    @Test func aPropertyTheEngineReadsOnlyAtLoadIsNamedInTheReply() async throws {
        // (150, 650) is on the tile either way, (400, 650) only at the small amount.
        try await withWMHost(points: [(150, 650), (400, 650)]) { session in
            func onTile(_ pixel: PixelRGBA, _ colour: String) -> Bool { colour == "orange" ? pixel.red > 120 : pixel.blue > 120 && pixel.red < 80 }
            let loaded = try await session.client.load(session.parameters("wm-reload"))
            #expect(loaded.properties.map(\.name) == ["tilecolor", "parallaxamount"])
            #expect(loaded.properties.last == DeclaredProperty(name: "parallaxamount", type: "slider", label: "Parallax amount", value: 0.1, minimum: 0, maximum: 2, step: 0.1))
            try await session.client.pointerAndWait(x: 0.5, y: 0.5)
            var sample = try #require(try await session.frames(8).last)
            #expect(onTile(sample.pixels[0], "orange") && onTile(sample.pixels[1], "orange"), "at amount 0.1 both points are on the tile: \(sample.pixels)")
            let before = sample

            // A colour is applied to the running scene: nothing to load again.
            #expect(try await session.client.setProperties(["tilecolor": "0 0 1"]) == [])
            // The amount is not: taken, named, and the picture keeps the old amount.
            #expect(try await session.client.setProperties(["parallaxamount": 1]) == ["parallaxamount"])
            sample = try #require(try await session.frames(8).last)
            #expect(onTile(sample.pixels[0], "blue") && onTile(sample.pixels[1], "blue"), "still in place, now blue: \(sample.pixels)")
            #expect(sample.number > before.number && sample.time > before.time, "nothing was loaded again")
            // Both in one request: only the one that needs a load is named.
            #expect(try await session.client.setProperties(["parallaxamount": 1, "tilecolor": "1 0.5 0"]) == ["parallaxamount"])
            // Back at the loaded value nothing is waiting for a load.
            #expect(try await session.client.setProperties(["parallaxamount": 0.1]) == [])
            #expect(try await session.client.setProperties(["parallaxamount": 1]) == ["parallaxamount"])

            // A resize loads with the values in force, so it shows the amount as well.
            let resized = try await session.client.resize(width: 1280, height: 720)
            #expect(resized.properties.last?.value == 1)
            try await session.client.pointerAndWait(x: 0.5, y: 0.5)
            sample = try #require(try await session.frames(8).last)
            #expect(onTile(sample.pixels[0], "orange") && !onTile(sample.pixels[1], "orange"), "at amount 1 the tile rests far to the left: \(sample.pixels)")
            #expect(sample.time > before.time, "the clock went on across the load")

            // In a scene without such a binding no property needs a load.
            try await session.client.load(session.parameters("dg-synthetic"))
            #expect(try await session.client.setProperties(["tilecolor": "0 0 1"]) == [])
        }
    }

    /// `dg-reload` binds the tile's `size` to the property `tilesize`. mirage reads the binding
    /// while it builds the scene, names the property in its reply and shows the new size after a
    /// load. This engine does not read a user binding at an object's `size` at all: it uses the
    /// value written in the scene file. The property is declared and accepted, changes nothing,
    /// and nothing is named for a load, because no load would show it.
    @Test func aUserBindingOnAnObjectsSizeIsNotRead() async throws {
        // (150, 540) is inside the tile at its width of 400 (x 120..<520) and would be outside it at 200.
        try await withWMHost(points: [(150, 540)]) { session in
            let loaded = try await session.client.load(session.parameters("dg-reload", properties: ["tilesize": "200 240"]))
            #expect(loaded.properties.map(\.name) == ["tilecolor", "tilesize"])
            #expect(loaded.properties.last?.value == "200 240", "the value in effect is reported as given")
            var sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.tile(x: 150, y: 540, time: sample.time), tolerance: 1),
                    "the tile has its authored width: \(sample.pixels[0])")
            #expect(try await session.client.setProperties(["tilesize": "100 100"]) == [])
            sample = try #require(SyntheticScene.awayFromWrap(try await session.frames(6)).last)
            #expect(sample.pixels[0].isClose(to: SyntheticScene.tile(x: 150, y: 540, time: sample.time), tolerance: 1), "\(sample.pixels[0])")
        }
    }

    // MARK: A scene that stands still

    /// A scene in which nothing changes: this engine notices that a frame would repeat the
    /// picture and presents nothing. No `frame` line then proves that the host is alive, so the
    /// host writes `stats` every second for as long as the engine's own frame counter moves.
    @Test func aStillScenePresentsNothingAndTheHostKeepsTalking() async throws {
        try await withWMHost(points: [(160, 90), (640, 360)], configure: { $0.hangTimeout = 2 }) { session in
            // dg-corners without its backdrop (the only thing in it that follows the clock).
            let item = try WMSupport.variant(of: "dg-corners", in: session.scratch, as: "wm-still") { scene in
                let objects = try #require(scene["objects"] as? [[String: Any]])
                scene["objects"] = objects.filter { ($0["id"] as? Int) != 10 }
            }
            var parameters = session.parameters("dg-corners")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.drawableObjects == 2 && loaded.layersBuilt == 2)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.frames >= 1 }, "the first frame arrives")
            let first = try #require(recorder.samples.last)
            #expect(first.pixels[0] == PixelRGBA(255, 0, 0) && first.pixels[1] == PixelRGBA(13, 13, 20), "tile and clear colour: \(first.pixels)")

            try await Task.sleep(nanoseconds: 1_000_000_000)
            let framesBefore = recorder.frames
            recorder.clear()
            try await Task.sleep(nanoseconds: 5_000_000_000)
            #expect(recorder.frames - framesBefore <= 2, "a still scene presents (next to) nothing: \(recorder.frames - framesBefore) frames in 5 s")
            #expect(recorder.exit == nil, "silence of frames is not a hang: \(String(describing: recorder.exit))")
            let stats = recorder.stats
            #expect(stats.count >= 4 && stats.count <= 7, "about one stats line per second: \(stats.count) in 5 s")
            #expect(stats.allSatisfy { $0.loaded && !$0.paused })
            let firstStats = try #require(stats.first), lastStats = try #require(stats.last)
            #expect(lastStats.time > firstStats.time + 2, "the scene clock runs: \(stats.map(\.time))")
            // Standing still is not being slow: the engine completes its frames, it only presents none.
            #expect(!recorder.logs.contains { $0.contains("frames per second of the") }, "\(recorder.logs)")

            // Something changes: a frame is presented again.
            let before = recorder.frames
            try await session.client.pause()
            try await session.client.resume()
            #expect(await WMSupport.waitUntil(timeout: 5) { recorder.frames > before }, "a resume presents a frame")
        }
    }

    /// With `--every-frame` the engine's reuse of unchanged work is switched off and the same
    /// still scene is published on every tick, as the mirage host does. For tools that wait for
    /// frame N (scenehost-view --frames N).
    @Test func everyFramePublishesAStillSceneOnEveryTick() async throws {
        try await withWMHost(points: [(160, 90)], arguments: ["--every-frame", "--pool", "5"]) { session in
            let item = try WMSupport.variant(of: "dg-corners", in: session.scratch, as: "wm-still") { scene in
                let objects = try #require(scene["objects"] as? [[String: Any]])
                scene["objects"] = objects.filter { ($0["id"] as? Int) != 10 }
            }
            var parameters = session.parameters("dg-corners")
            parameters.item = item.path
            try await session.client.load(parameters)
            let start = Date()
            let frames = try await session.frames(45, timeout: 10)
            let seconds = Date().timeIntervalSince(start)
            #expect(seconds > 1.0 && seconds < 3.0, "45 frames at 30 per second took \(seconds) s")
            #expect(frames.allSatisfy { $0.pixels[0] == PixelRGBA(255, 0, 0) })
        }
    }

    // MARK: A video inside a package

    /// `wm-pkgvideo`: the clip is a plain MP4 inside `scene.pkg`. This engine plays such a clip
    /// from a copy in the temporary directory and never removes the copy. The host's answer: the
    /// temporary directory of its process is `<cacheDir>/tmp-<pid>`, emptied when the scene is
    /// unloaded and removed when the host ends. Without a cache directory the engine has no place
    /// for the copy: its renderer gives the scene up, and the load fails with the engine's reason.
    /// (The engine raises its first-frame callback in that case too; the host does not take that
    /// for a frame.)
    @Test func aVideoInsideAPackageIsCopiedOnlyIntoTheCacheDirectory() async throws {
        let userTemporary = FileManager.default.temporaryDirectory
        func clips(in directory: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("wallpaper-machine-video-") }.sorted()
        }
        let before = clips(in: userTemporary)
        try await withWMHost(points: [(60, 60), (580, 350), (320, 208), (200, 120)]) { session in
            let loaded = try await session.client.load(session.parameters("wm-pkgvideo", width: 640, height: 416))
            #expect(loaded.ok && loaded.layersBuilt == 1 && loaded.issues.isEmpty, "\(loaded.issues)")
            let pid = try #require(session.client.hostPID)
            let temporary = session.cache.appendingPathComponent("tmp-\(pid)")
            let copies = clips(in: temporary)
            #expect(copies.count == 1 && copies[0].hasSuffix(".mp4"), "the engine's copy of the clip: \(copies)")
            _ = try await session.frames(10)
            let running = try await session.frames(30)
            #expect(Set(running.map { $0.pixels.map(\.description).joined() }).count >= 5, "the clip plays")
            #expect(try #require(running.last).pixels.filter { $0 != PixelRGBA(0, 0, 0) }.count >= 3)

            try await session.client.unload()
            #expect(clips(in: temporary).isEmpty, "unloading empties the temporary directory")
            #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)

            // Without a cache directory there is no place for the copy.
            var parameters = session.parameters("wm-pkgvideo", width: 640, height: 416)
            parameters.cacheDirectory = nil
            let text = await session.failure(parameters)
            #expect(text.contains("the engine cannot draw the scene") && text.contains("dg_clip"), "the only layer needs the clip: \(text)")
            #expect(session.recorder.exit == nil, "a failed load, not a dead host: \(String(describing: session.recorder.exit))")
            // The host goes on, and with a cache directory the same item plays again.
            let again = try await session.client.load(session.parameters("wm-pkgvideo", width: 640, height: 416))
            #expect(again.ok)
            #expect(try await session.frames(3).count >= 3)
        }
        #expect(clips(in: userTemporary) == before, "no copy of the clip in the user's temporary directory")
    }
}
