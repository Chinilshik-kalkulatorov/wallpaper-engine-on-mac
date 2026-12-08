import Foundation
import SceneHostKit
import Testing

/// Increment 6 on this host: sound from the agent's audio ring for scenes that read it
/// (`audio`, `stats.readsAudio`, `audioFrames`, `audioPeak`), Wallpaper Engine's per-wallpaper
/// options through the engine's own colour pass, and the hidden `--audio-probe` mode.
///
/// Fixtures of our own (`Fixtures/README.md`): `wm-audio-shader` (one layer whose shader reads
/// `g_AudioSpectrum64Left` and `...Right`: red and green follow the loudest band of each side,
/// (0.1, 0.1, 0.3) in silence) and `wm-audio-script` (a tile whose alpha a script sets from
/// `engine.registerAudioBuffers`: shown while a band of the average is above 0.25). The colour
/// tests write an assets folder of their own with a colour pass written for them
/// (`materials/util/ccsimple.json` and its shaders: the documented arithmetic, not Wallpaper
/// Engine's shader); the real colour tables are used only when `content/real/library` is here.
@Suite(.serialized) struct WMIncrementSixTests {
    // MARK: Helpers

    static let silent = PixelRGBA(26, 26, 77)

    private func refusal(_ body: () async throws -> Void) async -> String? {
        do {
            try await body()
            return nil
        } catch SceneHostClientError.requestFailed(let text) {
            return text
        } catch {
            return "another error: \(error)"
        }
    }

    /// A ring in the session's scratch directory with a synthetic source written into it at real speed.
    static func ring(in session: WMSession, _ signal: AudioTestSignal = .tones(frequencies: [1000], dBFS: -6),
                     rate: Int = 48000) throws -> (path: String, pump: AudioRingPump) {
        let path = session.scratch.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path, sampleRate: rate)
        let pump = AudioRingPump(file: file, source: try AudioTestSource(signal: signal, sampleRate: rate))
        pump.start()
        return (path, pump)
    }

    /// Waits until the newest frame shows a pixel for which `test` holds, and returns it; nil
    /// when none did within the time.
    static func waitForPixel(_ session: WMSession, timeout: Double = 10, _ test: @escaping @Sendable (PixelRGBA) -> Bool) async -> PixelRGBA? {
        let recorder = session.recorder
        final class Found: @unchecked Sendable {
            let lock = NSLock()
            var pixel: PixelRGBA?
        }
        let found = Found()
        let started = ProcessInfo.processInfo.systemUptime
        final class Trace: @unchecked Sendable {
            let lock = NSLock()
            var evaluations = 0
            var last: (Double, Int, String) = (0, 0, "-")
            var verdicts: [Bool: Int] = [:]
        }
        let trace = Trace()
        let met = await WMSupport.waitUntil(timeout: timeout) {
            let samples = recorder.samples
            let pixel = samples.last?.pixels.first
            trace.lock.withLock {
                trace.evaluations += 1
                trace.last = (ProcessInfo.processInfo.systemUptime - started, samples.count, pixel.map { "\($0)" } ?? "-")
            }
            guard let pixel else { return false }
            let verdict = test(pixel)
            trace.lock.withLock { trace.verdicts[verdict, default: 0] += 1 }
            guard verdict else { return false }
            found.lock.withLock { found.pixel = pixel }
            return true
        }
        let ended = ProcessInfo.processInfo.systemUptime - started
        lastWait = trace.lock.withLock {
            "wait: \(trace.evaluations) evaluations, the last at +\(String(format: "%.3f", trace.last.0)) s with \(trace.last.1) samples, "
                + "pixel \(trace.last.2); the test said true \(trace.verdicts[true] ?? 0) and false \(trace.verdicts[false] ?? 0) times; "
                + "test(104, 104, 255) is \(test(PixelRGBA(104, 104, 255))), test(26, 26, 77) is \(test(PixelRGBA(26, 26, 77))); "
                + "returned \(met) after \(String(format: "%.3f", ended)) s"
        }
        return met ? found.lock.withLock { found.pixel } : nil
    }

    /// What the last `waitForPixel` saw (diagnostics of a failure).
    nonisolated(unsafe) static var lastWait = "" 

    static func newestStats(_ session: WMSession) -> StatsEvent? { session.recorder.stats.last }

    /// What arrived since `since` (system uptime), for a failure message: every frame (number,
    /// scene time, arrival, the first pixel, render time) and every `stats` line (scene time,
    /// arrival, frames, frames that repeated the picture, skipped), then the end of the host's log.
    static func timeline(_ session: WMSession, since: Double) -> String {
        let recorder = session.recorder
        func at(_ t: Double) -> String { String(format: "+%.2fs", t - since) }
        var lines = recorder.samples.map { sample in
            (sample.received, "frame \(sample.number) t=\(String(format: "%.3f", sample.time)) \(at(sample.received)) "
                + "\(sample.pixels.first.map { "\($0)" } ?? "-") render \(String(format: "%.1f", sample.renderMilliseconds)) ms")
        }
        lines += zip(recorder.stats, recorder.statsReceived).map { stats, received in
            (received, "stats t=\(String(format: "%.3f", stats.time)) \(at(received)) frames \(stats.frames) "
                + "unchanged \(stats.unchanged) skipped \(stats.skipped) fps \(String(format: "%.1f", stats.fps))")
        }
        let ordered = lines.sorted { $0.0 < $1.0 }.map(\.1)
        return "timeline since the request: " + ordered.joined(separator: " | ") + " || host log: " + String(session.hostLog.suffix(4000))
    }

    /// An assets folder with a colour pass written for these tests: Wallpaper Engine's
    /// documented parameters ((b/50)^2, (c/50)^0.5, (s/50)^0.5, h/100 - 0.5) applied as
    /// brightness times, contrast around 0.5, saturation towards Rec. 709 luma, and a hue turn in
    /// HSV, clamped at the end. Not Wallpaper Engine's shader.
    static func colourPassAssets(in scratch: URL) throws -> URL {
        let assets = scratch.appendingPathComponent("test-assets", isDirectory: true)
        let util = assets.appendingPathComponent("materials/util", isDirectory: true)
        let shaders = assets.appendingPathComponent("shaders", isDirectory: true)
        try FileManager.default.createDirectory(at: util, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shaders, withIntermediateDirectories: true)
        try Data(#"{ "passes": [ { "shader": "ccsimple", "depthtest": "disabled", "depthwrite": "disabled", "cullmode": "nocull", "textures": [ "_rt_FullFrameBuffer" ] } ] }"#.utf8)
            .write(to: util.appendingPathComponent("ccsimple.json"))
        try Data("""
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            attribute vec3 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;
            void main() {
            	gl_Position = vec4(a_Position, 1.0);
            	v_TexCoord = a_TexCoord;
            }
            """.utf8).write(to: shaders.appendingPathComponent("ccsimple.vert"))
        try Data("""
            // Written for the Driftglass tests. Not Wallpaper Engine content.
            // [COMBO] {"material":"col","combo":"COL","type":"options","default":0}
            // [COMBO] {"material":"lut","combo":"LUT","type":"options","default":0}
            uniform sampler2D g_Texture0; // {"material":"framebuffer","hidden":true}
            uniform vec4 g_Params; // {"material":"params","default":"1 1 1 0"}
            uniform float g_LutParams; // {"material":"lutparams","default":1}
            varying vec2 v_TexCoord;

            vec3 toHsv(vec3 c) {
            	float high = max(c.r, max(c.g, c.b));
            	float low = min(c.r, min(c.g, c.b));
            	float span = high - low;
            	float hue = 0.0;
            	if (span > 0.0) {
            		if (high == c.r) { hue = (c.g - c.b) / span; }
            		else if (high == c.g) { hue = 2.0 + (c.b - c.r) / span; }
            		else { hue = 4.0 + (c.r - c.g) / span; }
            	}
            	hue = frac(hue / 6.0 + 1.0);
            	return vec3(hue, high > 0.0 ? span / high : 0.0, high);
            }

            vec3 fromHsv(vec3 c) {
            	vec3 k = clamp(abs(frac(vec3(c.x, c.x, c.x) + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - vec3(3.0, 3.0, 3.0)) - vec3(1.0, 1.0, 1.0), 0.0, 1.0);
            	return c.z * mix(vec3(1.0, 1.0, 1.0), k, c.y);
            }

            void main() {
            	vec4 colour = texSample2D(g_Texture0, v_TexCoord);
            #if COL
            	vec3 c = colour.rgb * g_Params.x;
            	c = (c - vec3(0.5, 0.5, 0.5)) * g_Params.y + vec3(0.5, 0.5, 0.5);
            	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
            	c = mix(vec3(luma, luma, luma), c, g_Params.z);
            	c = clamp(c, 0.0, 1.0);
            	vec3 hsv = toHsv(c);
            	hsv.x = frac(hsv.x + g_Params.w + 1.0);
            	colour.rgb = fromHsv(hsv);
            #endif
            	gl_FragColor = colour;
            }
            """.utf8).write(to: shaders.appendingPathComponent("ccsimple.frag"))
        return assets
    }

    // MARK: hello

    @Test func helloSaysTheHostTakesSoundAndTheOptions() async throws {
        let client = SceneHostClient(configuration: .init(executable: WMSupport.host), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(hello.takes == ["setMuted", "setVolume", "setRate", "fps", "buttons", "audio", "color", "brightness", "contrast",
                                "saturation", "hue", "filter", "filterStrength", "parallax", "quality"],
                "`quality` is round 2 of 1.0.0")
        #expect(!hello.doesTake(HostTake.flip), "the client mirrors, as before")
        // The audio request needs no scene.
        try await client.setAudio(ring: nil, enabled: false)
        await client.terminate()
    }

    // MARK: Sound

    @Test func aShaderThatReadsTheSpectrumHearsTheRingAndRestsWithoutIt() async throws {
        try await withWMHost(points: [(160, 90)]) { session in
            let (path, pump) = try Self.ring(in: session)
            defer { pump.stop() }
            // No audio request: silence, and the host says so.
            let loaded = try await session.client.load(session.parameters("wm-audio-shader", width: 320, height: 180))
            #expect(loaded.ok)
            #expect(await Self.waitForPixel(session) { $0.isClose(to: Self.silent, tolerance: 2) } != nil)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { Self.newestStats(session)?.readsAudio == true }, "\(recorder.stats.last.map { "\($0)" } ?? "no stats")")
            let told = loaded.diagnostics.contains { $0.contains("is given silence") } || recorder.logs.contains { $0.contains("is given silence") }
            #expect(told, "\(loaded.diagnostics) \(recorder.logs)")
            #expect(Self.newestStats(session)?.audioPeak == 0 && Self.newestStats(session)?.audioFrames == 0)
            // The ring: a tone of 1 kHz at -6 dBFS on both sides lifts red and green.
            try await session.client.setAudio(ring: path, enabled: true)
            let loud = await Self.waitForPixel(session) { $0.red > 150 && $0.green > 150 }
            #expect(loud != nil, "\(String(describing: recorder.samples.last?.pixels))")
            #expect(await WMSupport.waitUntil(timeout: 5) { (Self.newestStats(session)?.audioPeak ?? 0) > 0.5 && (Self.newestStats(session)?.audioFrames ?? 0) > 9600 },
                    "\(String(describing: Self.newestStats(session)))")
            // Enabled false: silence again within moments (the engine lets the spectrum fall within 250 ms).
            try await session.client.setAudio(ring: path, enabled: false)
            #expect(await Self.waitForPixel(session, timeout: 5) { $0.isClose(to: Self.silent, tolerance: 2) } != nil,
                    "\(String(describing: recorder.samples.last?.pixels))")
            #expect(await WMSupport.waitUntil(timeout: 5) { Self.newestStats(session)?.audioPeak == 0 })
            // On again, and a new load says that the sound is delivered.
            try await session.client.setAudio(ring: path, enabled: true)
            let again = try await session.client.load(session.parameters("wm-audio-shader", width: 320, height: 180))
            #expect(await Self.waitForPixel(session) { $0.red > 150 } != nil)
            let delivered = await WMSupport.waitUntil(timeout: 5) {
                again.diagnostics.contains { $0.contains("hands it the sound") } || recorder.logs.contains { $0.contains("hands it the sound") }
            }
            #expect(delivered, "\(again.diagnostics) \(recorder.logs)")
            // Paused, no frame is handed on; resumed, they flow again.
            try await session.client.pause()
            try await Task.sleep(nanoseconds: 2_500_000_000)
            let pausedAt = Self.newestStats(session)?.audioFrames ?? 0
            try await Task.sleep(nanoseconds: 2_200_000_000)
            #expect((Self.newestStats(session)?.audioFrames ?? -1) == pausedAt, "\(recorder.stats.suffix(3).map { $0.audioFrames ?? -1 })")
            try await session.client.resume()
            #expect(await WMSupport.waitUntil(timeout: 5) { (Self.newestStats(session)?.audioFrames ?? 0) > pausedAt })
            #expect(recorder.errors.isEmpty && recorder.exit == nil, "\(recorder.errors)")
        }
    }

    @Test func aScriptThatRegistersAudioBuffersHearsTheRing() async throws {
        try await withWMHost(points: [(160, 90)]) { session in
            let (path, pump) = try Self.ring(in: session)
            defer { pump.stop() }
            try await session.client.load(session.parameters("wm-audio-script", width: 320, height: 180))
            // Silence: the tile is hidden; the clear colour shows.
            let clear = PixelRGBA(13, 13, 20)
            #expect(await Self.waitForPixel(session) { $0.isClose(to: clear, tolerance: 2) } != nil,
                    "\(String(describing: session.recorder.samples.last?.pixels))")
            #expect(await WMSupport.waitUntil(timeout: 5) { Self.newestStats(session)?.readsAudio == true })
            try await session.client.setAudio(ring: path, enabled: true)
            #expect(await Self.waitForPixel(session) { $0.isClose(to: PixelRGBA(255, 128, 0), tolerance: 2) } != nil,
                    "\(String(describing: session.recorder.samples.last?.pixels))")
            try await session.client.setAudio(ring: path, enabled: false)
            #expect(await Self.waitForPixel(session, timeout: 5) { $0.isClose(to: clear, tolerance: 2) } != nil)
        }
    }

    @Test func aRingAtAnotherRateIsResampledForTheEngine() async throws {
        try await withWMHost(points: [(160, 90)]) { session in
            let (path, pump) = try Self.ring(in: session, rate: 44100)
            defer { pump.stop() }
            try await session.client.setAudio(ring: path, enabled: true)
            try await session.client.load(session.parameters("wm-audio-shader", width: 320, height: 180))
            #expect(await Self.waitForPixel(session) { $0.red > 150 } != nil, "\(String(describing: session.recorder.samples.last?.pixels))")
            #expect(await WMSupport.waitUntil(timeout: 5) { (Self.newestStats(session)?.audioPeak ?? 0) > 0.5 })
            #expect(!session.hostLog.contains("refused the frames"), "\(session.hostLog.suffix(400))")
        }
    }

    @Test func aSceneThatReadsNoSoundSaysSo() async throws {
        try await withWMHost { session in
            try await session.client.load(session.parameters("dg-synthetic", width: 320, height: 180))
            #expect(await WMSupport.waitUntil(timeout: 5) { Self.newestStats(session) != nil })
            #expect(Self.newestStats(session)?.readsAudio == false)
        }
    }

    @Test func aHostileRingOrFilterNeverCrashesTheHost() async throws {
        try await withWMHost(points: [(160, 90)]) { session in
            let garbage = session.scratch.appendingPathComponent("garbage.ring")
            try Data(repeating: 0x5A, count: 600_000).write(to: garbage)
            var header = Data(count: 4096)
            header.replaceSubrange(0..<4, with: Data("DGAR".utf8))
            for (offset, value) in [(4, 1), (8, 4096), (12, 2), (16, 1 << 30), (20, 1 << 28)] as [(Int, UInt32)] {
                withUnsafeBytes(of: value.littleEndian) { header.replaceSubrange(offset..<offset + 4, with: $0) }
            }
            let absurd = session.scratch.appendingPathComponent("absurd.ring")
            try header.write(to: absurd)
            let cases: [(String, String)] = [(garbage.path, "does not start with \"DGAR\""), (absurd.path, "power of two between"),
                                             (session.scratch.path, "not a regular file"), ("/nonexistent/pcm.ring", "does not exist")]
            for (path, reason) in cases {
                let text = await refusal { try await session.client.setAudio(ring: path, enabled: true) }
                #expect(text?.contains(reason) == true, "\(path): \(String(describing: text))")
            }
            try await session.client.load(session.parameters("wm-audio-shader", width: 320, height: 180))
            #expect(await Self.waitForPixel(session) { $0.isClose(to: Self.silent, tolerance: 2) } != nil)
            // Filters: a hostile name is a bad field; a table without an assets folder, or one the
            // folder does not hold, is refused; nothing changes.
            for hostile in ["../../../../etc/passwd", "/etc/passwd", "..", "a/b", String(repeating: "z", count: 65)] {
                let text = await refusal { try await session.client.setOptions(SceneOptions(filter: hostile)) }
                #expect(text?.contains("\"filter\"") == true, "\(hostile): \(String(describing: text))")
            }
            #expect(await refusal { try await session.client.setOptions(SceneOptions(filter: "lutx32_daisy")) }?.contains("named no assets folder") == true)
            let assets = try Self.colourPassAssets(in: session.scratch)
            var withAssets = session.parameters("wm-audio-shader", width: 320, height: 180)
            withAssets.assets = assets.path
            try await session.client.load(withAssets)
            #expect(await refusal { try await session.client.setOptions(SceneOptions(filter: "nosuchtable")) }?.contains("not in the assets folder") == true)
            // A load with such a filter is refused before it starts: the scene plays on.
            var bad = withAssets
            bad.options.filter = "nosuchtable"
            let reason = await session.failure(bad)
            #expect(reason.contains("not in the assets folder"), "\(reason)")
            session.recorder.clear()
            #expect(await WMSupport.waitUntil(timeout: 5) { !session.recorder.stats.isEmpty && Self.newestStats(session)?.loaded == true })
            #expect(session.recorder.exit == nil)
        }
    }

    // MARK: Options

    @Test func colourOptionsChangeThePictureLiveAndKeepTheClock() async throws {
        try await withWMHost(points: [(160, 90)]) { session in
            let assets = try Self.colourPassAssets(in: session.scratch)
            var parameters = session.parameters("wm-audio-shader", width: 320, height: 180)
            parameters.assets = assets.path
            try await session.client.load(parameters)
            #expect(await Self.waitForPixel(session) { $0.isClose(to: Self.silent, tolerance: 2) } != nil)
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let clockBefore = Self.newestStats(session)?.time ?? 0
            #expect(clockBefore > 0.5, "\(clockBefore)")
            // Brightness 100: four times as bright (the pass is switched on: the engine loads the
            // scene again by itself, and its clock goes on).
            session.recorder.clear()
            let asked = ProcessInfo.processInfo.systemUptime
            try await session.client.setOptions(SceneOptions(color: true, brightness: 100))
            let answered = ProcessInfo.processInfo.systemUptime - asked
            let bright = await Self.waitForPixel(session) { $0.isClose(to: PixelRGBA(102, 102, 255), tolerance: 3) }
            print("COLOUR-WAIT bright \(String(describing: bright)): \(Self.lastWait)")
            #expect(bright != nil, "\("setOptions answered after \(String(format: "%.3f", answered)) s; \(Self.lastWait); " + "message made at +\(String(format: "%.3f", ProcessInfo.processInfo.systemUptime - asked)) s; \(Self.timeline(session, since: asked))")")
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { (recorder.stats.last?.time ?? 0) > clockBefore + 0.5 })
            #expect(recorder.samples.allSatisfy { $0.time >= clockBefore - 0.1 }, "the clock went back: \(recorder.samples.map(\.time).prefix(5)) after \(clockBefore)")
            // Saturation 0 with brightness back at 50: the luma, grey (a live change of values).
            try await session.client.setOptions(SceneOptions(brightness: 50, saturation: 0))
            #expect(await Self.waitForPixel(session) { $0.isClose(to: PixelRGBA(29, 29, 29), tolerance: 3) } != nil,
                    "\(String(describing: recorder.samples.last?.pixels))")
            // A quarter turn of hue: (0.1, 0.1, 0.3) becomes (0.3, 0.1, 0.2).
            try await session.client.setOptions(SceneOptions(saturation: 50, hue: 75))
            #expect(await Self.waitForPixel(session) { $0.isClose(to: PixelRGBA(77, 26, 51), tolerance: 3) } != nil,
                    "\(String(describing: recorder.samples.last?.pixels))")
            // The rate keeps the colours (before increment 6 it sent the defaults with it).
            let beforeRate = recorder.stats.last?.time ?? 0
            try await session.client.setRate(1.5)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            // No load: the clock goes on at the new rate, it does not jump.
            #expect(recorder.samples.allSatisfy { $0.time < beforeRate + 6 }, "\(recorder.samples.suffix(4).map(\.time)) after \(beforeRate)")
            #expect(recorder.samples.last?.pixels.first?.isClose(to: PixelRGBA(77, 26, 51), tolerance: 3) == true,
                    "after the rate: \(recorder.samples.suffix(4).map { "\($0.time): \($0.pixels)" }); host: \(session.hostLog.suffix(3000))")
            // A resize keeps them too.
            try await session.client.resize(width: 320, height: 180)
            #expect(await Self.waitForPixel(session) { $0.isClose(to: PixelRGBA(77, 26, 51), tolerance: 3) } != nil)
            // The switch off: the picture as it was.
            try await session.client.setOptions(SceneOptions(color: false, parallax: false))
            #expect(await Self.waitForPixel(session) { $0.isClose(to: Self.silent, tolerance: 2) } != nil,
                    "\(String(describing: recorder.samples.last?.pixels))")
            // From a load, in force for the first frame.
            parameters.options = SceneOptions(color: true, saturation: 0)
            try await session.client.load(parameters)
            #expect(await Self.waitForPixel(session) { $0.isClose(to: PixelRGBA(29, 29, 29), tolerance: 3) } != nil)
            #expect(recorder.errors.isEmpty && recorder.exit == nil, "\(recorder.errors)")
        }
    }

    /// `parallax` false holds the camera in the centre: on `wm-parallax0` (delay 0, the tile has
    /// parallax depth 1; `EngineDifferenceTests.thePointerMovesAParallaxLayer`) the tile then
    /// lies where the scene file puts it (x 120..<520: off the left point, on the other two),
    /// without the rest displacement of the camera, and the pointer at either edge does not move
    /// it. True again, the pointer moves it. Live and from a load.
    @Test func parallaxOffHoldsTheCameraStill() async throws {
        try await withWMHost(points: [(95, 520), (480, 520), (290, 520)]) { session in
            func onTile(_ pixel: PixelRGBA) -> Bool { pixel.red > 120 }
            func pattern(x: Double) async throws -> [Bool] {
                try await session.client.pointerAndWait(x: x, y: 0.5)
                return try #require(try await session.frames(10).last).pixels.map(onTile)
            }
            try await session.client.load(session.parameters("wm-parallax0"))
            #expect(try await pattern(x: 1) == [true, false, true], "parallax on, pointer right")
            try await session.client.setOptions(SceneOptions(parallax: false))
            let held = [false, true, true]
            #expect(try await pattern(x: 0.99) == held, "parallax off, pointer right")
            #expect(try await pattern(x: 0) == held, "parallax off, pointer left")
            try await session.client.setOptions(SceneOptions(parallax: true))
            #expect(try await pattern(x: 1) == [true, false, true], "on again, pointer right")
            var parameters = session.parameters("wm-parallax0")
            parameters.options = SceneOptions(parallax: false)
            try await session.client.load(parameters)
            #expect(try await pattern(x: 1) == held, "off from a load, pointer right")
            #expect(try await pattern(x: 0.01) == held, "off from a load, pointer left")
        }
    }

    @Test(.enabled(if: RealLibraryTests.present, RealLibraryTests.missing))
    func theColourTablesOfTheRealAssetsFilterThePicture() async throws {
        // Two tables of the real base files, whatever they are called: the first two in order.
        let tables = ((try? FileManager.default.contentsOfDirectory(atPath: RealLibraryTests.assets.appendingPathComponent("materials/lut").path)) ?? [])
            .filter { $0.hasSuffix(".tex") }.map { String($0.dropLast(4)) }.sorted()
        try #require(tables.count >= 2)
        try await withWMHost(points: [(160, 90)]) { session in
            var parameters = session.parameters("wm-audio-shader", width: 320, height: 180)
            parameters.assets = RealLibraryTests.assets.path
            try await session.client.load(parameters)
            let plain = await Self.waitForPixel(session) { $0.isClose(to: Self.silent, tolerance: 2) }
            #expect(plain != nil)
            var seen: [PixelRGBA] = []
            for table in tables.prefix(2) {
                try await session.client.setOptions(SceneOptions(filter: table, filterStrength: 100))
                let before = seen
                let filtered = await Self.waitForPixel(session) { !$0.isClose(to: Self.silent, tolerance: 3) && !before.contains($0) }
                #expect(filtered != nil, "\(table): \(String(describing: session.recorder.samples.last?.pixels))")
                if let filtered { seen.append(filtered) }
            }
            // Strength 0: no filter.
            try await session.client.setOptions(SceneOptions(filterStrength: 0))
            #expect(await Self.waitForPixel(session) { $0.isClose(to: Self.silent, tolerance: 2) } != nil)
            // Wallpaper Engine's own colour pass of the real files: brightness 100 is brighter.
            try await session.client.setOptions(SceneOptions(color: true, brightness: 100))
            let brighter = await Self.waitForPixel(session) { $0.blue > 120 }
            #expect(brighter != nil, "\(String(describing: session.recorder.samples.last?.pixels))")
            #expect(session.recorder.exit == nil)
        }
    }

    // MARK: --audio-probe

    @Test func theAudioProbePrintsTheEnginesSpectrum() throws {
        let process = Process()
        process.executableURL = WMSupport.host
        process.arguments = ["--audio-probe", "tone:95+3000@-12", "--blocks", "3"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let document = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(document["stereo"] as? Bool == true && document["sampleRate"] as? Int == 48000 && document["blockFrames"] as? Int == 1600)
        let blocks = try #require(document["blocks"] as? [[String: Any]])
        #expect(blocks.count == 3)
        for block in blocks {
            let bins = try #require(block["bins"] as? [Double])
            #expect(bins.count == 128)
            let left = Array(bins[0..<64]), right = Array(bins[64..<128])
            #expect(left == right, "the same on both sides")
            let loudest = left.indices.sorted { left[$0] > left[$1] }.prefix(2).sorted()
            // 95 Hz lies in the band of one bin of about 23 Hz (band 3), 3 kHz in the widening bands.
            #expect(loudest.first == 3, "\(loudest)")
            #expect(left[3] > 0.6 && left[3] < 0.9, "-12 dBFS on a 48 dB scale is about 0.75: \(left[3])")
        }
        // A source it cannot use is refused with words and status 64.
        let bad = Process()
        bad.executableURL = WMSupport.host
        bad.arguments = ["--audio-probe", "tone:abc"]
        bad.standardError = Pipe()
        try bad.run()
        bad.waitUntilExit()
        #expect(bad.terminationStatus == 64)
    }
}
