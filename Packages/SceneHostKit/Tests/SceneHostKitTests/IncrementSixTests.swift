import Foundation
import SceneHostKit
import Testing

/// Increment 6 in the protocol: the `audio` request, the new `stats` fields, Wallpaper Engine's
/// per-wallpaper options in `load` and `setOptions`, and what the test host does with them.
@Suite struct IncrementSixCodecTests {
    @Test func theAudioRequestRoundTrips() throws {
        for request in [HostRequest.audio(ring: "/rt/audio/pcm.ring", enabled: true), .audio(ring: nil, enabled: false)] {
            let line = ProtocolCodec.encode(request: request, seq: 7)
            let decoded = try ProtocolCodec.decodeRequest(line)
            #expect(decoded.seq == 7 && decoded.request == request, "\(line)")
        }
        #expect(ProtocolCodec.encode(request: .audio(ring: nil, enabled: false), seq: 1) == #"{"enabled":false,"ring":null,"seq":1,"type":"audio"}"#)
        #expect(throws: ProtocolError.missingField("enabled")) { try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"audio","ring":"/a"}"#) }
        #expect(throws: ProtocolError.badField("ring")) { try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"audio","ring":"a/b","enabled":true}"#) }
        #expect(throws: ProtocolError.badField("ring")) { try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"audio","ring":7,"enabled":true}"#) }
        let long = "/" + String(repeating: "x", count: 1100)
        #expect(throws: ProtocolError.badField("ring")) { try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"audio","ring":"\#(long)","enabled":true}"#) }
        #expect(HostRequest.audio(ring: nil, enabled: true).typeName == "audio")
    }

    @Test func theEngineOptionsRoundTripInLoadAndSetOptions() throws {
        let options = SceneOptions(color: true, brightness: 100, contrast: 25.5, saturation: 0, hue: 75, filter: "lutx32_daisy",
                                   filterStrength: 40, parallax: false)
        let load = LoadParameters(item: "/i", assets: "/a", width: 64, height: 64, options: options)
        guard case .load(let parameters) = try ProtocolCodec.decodeRequest(ProtocolCodec.encode(request: .load(load), seq: 1)).request else {
            Issue.record("not a load"); return
        }
        #expect(parameters.options == options)
        let line = ProtocolCodec.encode(request: .setOptions(options), seq: 2)
        #expect(line.contains(#""filterStrength":40"#) && line.contains(#""color":true"#) && line.contains(#""parallax":false"#))
        #expect(try ProtocolCodec.decodeRequest(line).request == .setOptions(options))
        #expect(options.takesNeeded == ["color", "brightness", "contrast", "saturation", "hue", "filter", "filterStrength", "parallax"])
        #expect(options.hasEngineOptions && !SceneOptions(fps: 30).hasEngineOptions)
        // A line without the new names is the line of increment 4.
        #expect(ProtocolCodec.encode(request: .setOptions(SceneOptions(fps: 30)), seq: 3) == #"{"fps":30,"seq":3,"type":"setOptions"}"#)
    }

    @Test func impossibleValuesAndHostileFilterNamesAreBadFields() {
        for (name, value) in [("brightness", "101"), ("contrast", "-1"), ("saturation", "\"50\""), ("hue", "1e300"),
                              ("filterStrength", "200"), ("color", "1"), ("parallax", "\"yes\"")] {
            #expect(throws: ProtocolError.badField(name), "\(name)=\(value)") {
                try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"setOptions","\#(name)":\#(value)}"#)
            }
        }
        let hostile = ["../lut", "materials/lut/x", "/etc/passwd", ".", "..", String(repeating: "a", count: 65), "a b", "ä", "x\\y", "x\u{0}"]
        for name in hostile {
            #expect(!EngineOptionDefaults.isValidFilterName(name), "\(name)")
            let line = ProtocolCodec.encode(request: .setOptions(SceneOptions(filter: name)), seq: 1)
            #expect(throws: ProtocolError.badField("filter"), "\(name)") { try ProtocolCodec.decodeRequest(line) }
        }
        for name in ["", "lutx32_daisy", "80s_post-apocalyptic_action", "a.b", String(repeating: "a", count: 64)] {
            #expect(EngineOptionDefaults.isValidFilterName(name), "\(name)")
        }
    }

    @Test func theAudioFieldsOfStatsAreOptional() throws {
        let old = StatsEvent(footprint: 1, fps: 30, frames: 2, skipped: 0, paused: false, loaded: true, time: 1)
        let oldLine = ProtocolCodec.encode(event: .stats(old))
        #expect(!oldLine.contains("Audio") && !oldLine.contains("audio"))
        #expect(try ProtocolCodec.decodeEvent(oldLine) == .stats(old))
        let new = StatsEvent(footprint: 1, fps: 30, frames: 2, skipped: 0, paused: false, loaded: true, time: 1, readsAudio: true,
                             audioFrames: 96000, audioPeak: 0.8125)
        let newLine = ProtocolCodec.encode(event: .stats(new))
        #expect(newLine.contains(#""readsAudio":true"#) && newLine.contains(#""audioFrames":96000"#) && newLine.contains(#""audioPeak":0.8125"#))
        #expect(try ProtocolCodec.decodeEvent(newLine) == .stats(new))
    }

    @Test func engineOptionsKeepWhatIsNotGiven() {
        var options = EngineOptions()
        #expect(!options.colourPassActive && !options.filterActive && options.parallax)
        options.apply(SceneOptions(color: true))
        #expect(!options.colourPassActive, "every slider at 50 changes nothing")
        options.apply(SceneOptions(brightness: 60))
        #expect(options.colourPassActive && options.color && options.brightness == 60)
        options.apply(SceneOptions(filter: "x", filterStrength: 0))
        #expect(!options.filterActive && options.brightness == 60)
        #expect(EngineOptions(options.sceneOptions) == options)
    }
}

/// The test host with the parts of increment 6.
@Suite(.serialized) struct IncrementSixTestHostTests {
    static let pink = PixelRGBA(255, 0, 128)
    /// In a 256x160 frame the sound bar's track is x 0..<32, y 120..<160.
    static let barTop = (10, 121), barMiddle = (10, 141), barFoot = (10, 159)

    static func ring(in root: URL, tone: AudioTestSignal = .tones(frequencies: [1000], dBFS: -6)) throws -> (path: String, file: AudioRingFile, pump: AudioRingPump) {
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path)
        let pump = AudioRingPump(file: file, source: try AudioTestSource(signal: tone, sampleRate: 48000))
        pump.start()
        return (path, file, pump)
    }

    static func newestStats(_ recorder: Recorder) -> StatsEvent? { recorder.stats.last }

    @Test func theTestHostDrawsTheLoudnessOfTheRingAndSaysWhatItGot() async throws {
        let root = try AudioRingTests.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let (path, _, pump) = try Self.ring(in: root)
        defer { pump.stop() }
        try await withLoadedHost { client, recorder, _, _ in
            recorder.sampleAlso([Self.barTop, Self.barMiddle, Self.barFoot])
            // Before any audio request: no bar.
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(recorder.frames.suffix(5).allSatisfy { !$0.extra.contains(Self.pink) })
            try await client.setAudio(ring: path, enabled: true)
            // -6 dBFS peaks at 0.501: a bar of 20 of the track's 40 pixels.
            recorder.clearFrames()
            let shown = await TestSupport.waitUntil(timeout: 5) {
                recorder.frames.last?.extra == [PixelRGBA(0, 0, 0), Self.pink, Self.pink]
            }
            #expect(shown, "\(String(describing: recorder.frames.last?.extra))")
            let told = await TestSupport.waitUntil(timeout: 5) { (Self.newestStats(recorder)?.audioFrames ?? 0) > 4800 }
            #expect(told)
            let stats = try #require(Self.newestStats(recorder))
            #expect(stats.readsAudio == false, "the test host reads sound only with --reads-audio")
            #expect(abs((stats.audioPeak ?? 0) - 0.501) < 0.01, "\(String(describing: stats.audioPeak))")
            // Enabled false: silence, and the bar is gone.
            try await client.setAudio(ring: path, enabled: false)
            recorder.clearFrames()
            let gone = await TestSupport.waitUntil(timeout: 5) { (recorder.frames.last.map { !$0.extra.contains(Self.pink) }) ?? false }
            #expect(gone)
            // Back on, then the writer stops: within a quarter second the bar lies flat.
            try await client.setAudio(ring: path, enabled: true)
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.extra.last == Self.pink })
            pump.stop()
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.extra == [PixelRGBA(0, 0, 0), PixelRGBA(0, 0, 0), PixelRGBA(0, 0, 0)] },
                    "\(String(describing: recorder.frames.last?.extra))")
        }
    }

    @Test func readsAudioFollowsTheSwitchAndAHostWithoutAudioSaysNothing() async throws {
        try await withLoadedHost(extra: ["--reads-audio"]) { _, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { Self.newestStats(recorder)?.readsAudio == true })
            #expect(Self.newestStats(recorder)?.audioFrames == 0 && Self.newestStats(recorder)?.audioPeak == 0)
        }
        try await withLoadedHost(extra: ["--takes", "fps,setRate"]) { client, recorder, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { !recorder.stats.isEmpty })
            let stats = try #require(Self.newestStats(recorder))
            #expect(stats.readsAudio == nil && stats.audioFrames == nil && stats.audioPeak == nil)
            await #expect(throws: SceneHostClientError.self) { try await client.setAudio(ring: "/tmp/x", enabled: true) }
            do {
                try await client.setAudio(ring: nil, enabled: false)
                Issue.record("a host without audio took the request")
            } catch {
                #expect("\(error)" == "this host does not take audio")
            }
        }
    }

    @Test func aHostileRingIsRefusedAndTheHostPlaysOn() async throws {
        let root = try AudioRingTests.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let garbage = root.appendingPathComponent("garbage.ring").path
        FileManager.default.createFile(atPath: garbage, contents: Data(repeating: 0xAB, count: 70000))
        try await withLoadedHost { client, recorder, _, _ in
            for (ring, reason) in [(garbage, "does not start with \"DGAR\""), (root.appendingPathComponent("none").path, "does not exist"),
                                   (root.path, "not a regular file")] {
                do {
                    try await client.setAudio(ring: ring, enabled: true)
                    Issue.record("took \(ring)")
                } catch {
                    #expect("\(error)".contains(reason), "\(error)")
                }
            }
            // A ring path that is not absolute is a bad field of the request.
            do {
                try await client.setAudio(ring: "relative.ring", enabled: true)
                Issue.record("took a relative path")
            } catch {
                #expect("\(error)".contains("\"ring\""), "\(error)")
            }
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count > 10 } && recorder.exit == nil)
        }
    }

    @Test func colourOptionsChangeThePictureLiveAndFromALoad() async throws {
        try await withLoadedHost(properties: ["topleft": "0.5 0.5 0.5"]) { client, recorder, _, item in
            func quarters() async -> [PixelRGBA] {
                recorder.clearFrames()
                _ = await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 2 }
                return recorder.frames.last?.quarters ?? []
            }
            let grey = PixelRGBA(128, 128, 128)
            #expect(await quarters() == [grey, green, blue, white])
            // Brightness 100: (100/50)^2 = 4 times brighter, so the grey is white.
            try await client.setOptions(SceneOptions(color: true, brightness: 100))
            #expect(await quarters() == [white, green, blue, white])
            // Saturation 0 (brightness back at 50): grey, the luma of each colour.
            try await client.setOptions(SceneOptions(brightness: 50, saturation: 0))
            #expect(await quarters() == [grey, PixelRGBA(182, 182, 182), PixelRGBA(18, 18, 18), white])
            // Hue 75: a quarter turn; blue becomes (255, 0, 128).
            try await client.setOptions(SceneOptions(saturation: 50, hue: 75))
            #expect(await quarters() == [grey, PixelRGBA(0, 128, 255), PixelRGBA(255, 0, 128), white])
            #expect(recorder.logs.contains("options in force: color=true brightness=50 contrast=50 saturation=50 hue=75 filter= filterStrength=100 parallax=true"),
                    "\(recorder.logs)")
            // The switch off: the sliders stay and change nothing.
            try await client.setOptions(SceneOptions(color: false))
            #expect(await quarters() == [grey, green, blue, white])
            // From a load.
            _ = try await client.load(LoadParameters(item: item.path, assets: nil, width: 256, height: 160, fps: 60,
                                                     options: SceneOptions(color: true, saturation: 0)))
            #expect(await quarters() == [PixelRGBA(54, 54, 54), PixelRGBA(182, 182, 182), PixelRGBA(18, 18, 18), white])
        }
    }

    @Test func aFilterMustBeAColourTableOfTheAssetsAndAHostileNameIsRefused() async throws {
        let root = try AudioRingTests.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let lut = root.appendingPathComponent("assets/materials/lut", isDirectory: true)
        try FileManager.default.createDirectory(at: lut, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: lut.appendingPathComponent("my_table.tex").path, contents: Data([1]))
        try await withLoadedHost { client, recorder, _, item in
            do {
                try await client.setOptions(SceneOptions(filter: "my_table"))
                Issue.record("a filter without assets was taken")
            } catch {
                #expect("\(error)".contains("named no assets folder"), "\(error)")
            }
            for hostile in ["../../etc/passwd", "/etc/passwd", "..", String(repeating: "x", count: 65)] {
                do {
                    try await client.setOptions(SceneOptions(filter: hostile))
                    Issue.record("took \(hostile)")
                } catch {
                    #expect("\(error)".contains("\"filter\""), "\(error)")
                }
            }
            let assets = root.appendingPathComponent("assets").path
            _ = try await client.load(LoadParameters(item: item.path, assets: assets, width: 256, height: 160, fps: 60,
                                                     options: SceneOptions(filter: "my_table", filterStrength: 30)))
            #expect(recorder.logs.contains { $0.hasSuffix("filter=my_table filterStrength=30 parallax=true") }, "\(recorder.logs)")
            do {
                try await client.setOptions(SceneOptions(filter: "other_table"))
                Issue.record("a missing table was taken")
            } catch {
                #expect("\(error)".contains("not in the assets folder"), "\(error)")
            }
            try await client.setOptions(SceneOptions(filter: "", parallax: false))
            #expect(recorder.logs.last?.hasSuffix("filter= filterStrength=30 parallax=false") == true, "\(recorder.logs)")
            #expect(recorder.exit == nil)
        }
        // A host that takes none of them refuses them by name.
        try await withLoadedHost(extra: ["--takes", "fps"]) { client, _, _, _ in
            do {
                try await client.setOptions(SceneOptions(color: true, parallax: false))
                Issue.record("taken")
            } catch {
                #expect("\(error)" == "this host does not take color, parallax")
            }
        }
    }

    @Test func theViewerMakesARingAndPrintsWhatTheHostHeard() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let png = scratch.root.appendingPathComponent("frame.png")
        let viewer = Process()
        viewer.executableURL = TestSupport.viewer
        viewer.arguments = ["--host", TestSupport.testHost.path, "--item", scratch.item.path, "--size", "256x160", "--frames", "100",
                            "--audio", "tone:440@-6", "--option", "color=true", "--option", "hue=75", "--time", "2",
                            "--host-arg", "--reads-audio", "--png", png.path]
        let pipe = Pipe()
        viewer.standardOutput = pipe
        try viewer.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        viewer.waitUntilExit()
        #expect(viewer.terminationStatus == 0, "\(output)")
        #expect(output.contains("audio: tones(frequencies: [440.0], dBFS: -6.0)"), "\(output)")
        #expect(output.contains("host audio: readsAudio true"), "\(output)")
        #expect(output.contains("options in force: color=true"), "\(output)")
        #expect(FileManager.default.fileExists(atPath: png.path))
        // The viewer removed its ring directory.
        let left = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        #expect(!left.contains { $0.hasPrefix("dg-view-ring-\(viewer.processIdentifier)-") })
    }
}
