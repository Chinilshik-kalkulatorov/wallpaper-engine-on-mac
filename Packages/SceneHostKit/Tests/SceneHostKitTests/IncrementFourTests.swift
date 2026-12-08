import Foundation
import IOSurface
import SceneHostKit
import Testing

/// The optional parts added to protocol v1 in increment 4: `takes` in `hello`, `setVolume`,
/// `setRate`, `setOptions` (scaling, background, flip, scale, fps), the same values in `load`,
/// `scale` in `resize`, and `unchanged` in `stats`.
@Suite struct IncrementFourCodecTests {
    @Test func theNewRequestsTravelAsTheReadmeSays() throws {
        #expect(ProtocolCodec.encode(request: .setVolume(0.25), seq: 3) == #"{"seq":3,"type":"setVolume","volume":0.25}"#)
        #expect(ProtocolCodec.encode(request: .setRate(2), seq: 4) == #"{"rate":2,"seq":4,"type":"setRate"}"#)
        let options = SceneOptions(scaling: .fit, background: "0 0.5 1", flip: true, scale: 0.5, fps: 24)
        let line = ProtocolCodec.encode(request: .setOptions(options), seq: 5)
        #expect(line == #"{"background":"0 0.5 1","flip":true,"fps":24,"scale":0.5,"scaling":"fit","seq":5,"type":"setOptions"}"#)
        #expect(try ProtocolCodec.decodeRequest(line).request == .setOptions(options))
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":6,"type":"setVolume","volume":1}"#).request == .setVolume(1))
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":6,"type":"setRate","rate":0.5}"#).request == .setRate(0.5))
        // Only what is given is written; an empty request is a request all the same.
        #expect(ProtocolCodec.encode(request: .setOptions(SceneOptions(flip: false)), seq: 7) == #"{"flip":false,"seq":7,"type":"setOptions"}"#)
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":8,"type":"setOptions"}"#).request == .setOptions(SceneOptions()))
        // Volume and rate have requests of their own and are not part of setOptions.
        #expect(!ProtocolCodec.encode(request: .setOptions(SceneOptions(volume: 0.5, rate: 2, flip: true)), seq: 9).contains("volume"))
        #expect(ProtocolCodec.encode(request: .resize(width: 64, height: 32, fps: nil, scale: 0.5), seq: 10)
            == #"{"height":32,"scale":0.5,"seq":10,"type":"resize","width":64}"#)
        #expect(try ProtocolCodec.decodeRequest(#"{"seq":11,"type":"resize","width":64,"height":32,"scale":0.75}"#).request
            == .resize(width: 64, height: 32, fps: nil, scale: 0.75))
    }

    @Test func valuesOutsideTheProtocolAreBadFields() {
        func refused(_ line: String, _ field: String) {
            #expect(throws: ProtocolError.badField(field), "\(line)") { try ProtocolCodec.decodeRequest(line) }
        }
        refused(#"{"seq":1,"type":"setVolume","volume":1.5}"#, "volume")
        refused(#"{"seq":1,"type":"setVolume","volume":-0.1}"#, "volume")
        refused(#"{"seq":1,"type":"setVolume","volume":"loud"}"#, "volume")
        refused(#"{"seq":1,"type":"setRate","rate":0}"#, "rate")
        refused(#"{"seq":1,"type":"setRate","rate":-1}"#, "rate")
        refused(#"{"seq":1,"type":"setOptions","scaling":"cover"}"#, "scaling")
        refused(#"{"seq":1,"type":"setOptions","background":"red"}"#, "background")
        refused(#"{"seq":1,"type":"setOptions","background":"0 0 2"}"#, "background")
        refused(#"{"seq":1,"type":"setOptions","flip":1}"#, "flip")
        refused(#"{"seq":1,"type":"setOptions","scale":0}"#, "scale")
        refused(#"{"seq":1,"type":"setOptions","scale":1.5}"#, "scale")
        refused(#"{"seq":1,"type":"resize","width":64,"height":64,"scale":2}"#, "scale")
        refused(#"{"seq":1,"type":"load","item":"/i","width":64,"height":64,"volume":3}"#, "volume")
        #expect(throws: ProtocolError.missingField("volume")) { try ProtocolCodec.decodeRequest(#"{"seq":1,"type":"setVolume"}"#) }
    }

    @Test func aLoadCarriesTheOptionalValuesOnlyWhenTheyAreGiven() throws {
        var parameters = LoadParameters(item: "/items/a", assets: nil, width: 64, height: 64)
        let plain = ProtocolCodec.encode(request: .load(parameters), seq: 1)
        for field in ["volume", "rate", "scaling", "background", "flip", "scale"] {
            #expect(!plain.contains("\"\(field)\""), "an older host sees the line it always saw: \(plain)")
        }
        parameters.options = SceneOptions(volume: 0.5, rate: 2, scaling: .center, background: "1 0 0", flip: true, scale: 0.5)
        let line = ProtocolCodec.encode(request: .load(parameters), seq: 2)
        #expect(line.contains(#""volume":0.5"#) && line.contains(#""rate":2"#) && line.contains(#""scaling":"center""#))
        #expect(line.contains(#""background":"1 0 0""#) && line.contains(#""flip":true"#) && line.contains(#""scale":0.5"#))
        #expect(try ProtocolCodec.decodeRequest(line).request == .load(parameters))
    }

    @Test func helloSaysWhatTheHostTakes() throws {
        let old = #"{"type":"hello","protocol":1,"engine":"e","engineVersion":"1","pid":7,"maxWidth":64,"maxHeight":64,"transport":"mach-rendezvous"}"#
        guard case .hello(let before) = try ProtocolCodec.decodeEvent(old) else { Issue.record("not a hello"); return }
        #expect(before.takes == nil && !before.doesTake(HostTake.setVolume), "an older host sends no list")
        #expect(before.minimumRate == nil && before.maximumRate == nil)

        let hello = HelloEvent(engine: "e", engineVersion: "1", pid: 7, maximumWidth: 64, maximumHeight: 64,
                               transport: .machRendezvous, takes: ["setVolume", "fps"], minimumRate: 0.1, maximumRate: 2)
        let line = ProtocolCodec.encode(event: .hello(hello))
        #expect(line.contains(#""takes":["setVolume","fps"]"#) && line.contains(#""rateMin":0.1"#) && line.contains(#""rateMax":2"#))
        #expect(try ProtocolCodec.decodeEvent(line) == .hello(hello))
        #expect(hello.doesTake(HostTake.fps) && !hello.doesTake(HostTake.flip))
        // A host that takes nothing says so with an empty list, which is not "no list".
        let none = HelloEvent(engine: "e", engineVersion: "1", pid: 7, maximumWidth: 64, maximumHeight: 64,
                              transport: .machRendezvous, takes: [])
        #expect(ProtocolCodec.encode(event: .hello(none)).contains(#""takes":[]"#))
        #expect(throws: ProtocolError.badField("takes")) { try ProtocolCodec.decodeEvent(old.replacingOccurrences(of: "}", with: #","takes":[1]}"#)) }
    }

    @Test func statsCountTheTicksThatRepeatedThePicture() throws {
        let plain = StatsEvent(footprint: 1, fps: 30, frames: 60, skipped: 0, paused: false, loaded: true, time: 2)
        #expect(!ProtocolCodec.encode(event: .stats(plain)).contains("unchanged"))
        let still = StatsEvent(footprint: 1, fps: 0, frames: 1, skipped: 0, paused: false, loaded: true, time: 2, unchanged: 59)
        let line = ProtocolCodec.encode(event: .stats(still))
        #expect(line.contains(#""unchanged":59"#))
        #expect(try ProtocolCodec.decodeEvent(line) == .stats(still))
        #expect(try ProtocolCodec.decodeEvent(ProtocolCodec.encode(event: .stats(plain))) == .stats(plain))
    }

    /// Reported by the colleague who wrote the second host: a load with a start time of 1.7e308
    /// sent through the client was accepted instead of refused. The encoder rounded the number to
    /// six places by multiplying it with a million, which overflowed to infinity, and infinity is
    /// written as `null`: the host saw no start time at all.
    @Test func aStartTimeTooLargeToRoundTravelsAsItIs() throws {
        var parameters = LoadParameters(item: "/items/a", assets: nil, width: 64, height: 64)
        parameters.startTime = 1.7e308
        let line = ProtocolCodec.encode(request: .load(parameters), seq: 1)
        #expect(!line.contains("null,\"type\"") && !line.contains(#""time":null"#), "\(line)")
        guard case .load(let decoded) = try ProtocolCodec.decodeRequest(line).request else { Issue.record("not a load"); return }
        #expect(decoded.startTime == 1.7e308)
        // Ordinary values are rounded to a microsecond as before.
        parameters.startTime = 12.34567891
        #expect(ProtocolCodec.encode(request: .load(parameters), seq: 2).contains(#""time":12.345679"#))
    }

    @Test func theColourOfTheBarsIsThreeNumbersFromZeroToOne() {
        #expect(SceneOptions.colour("0 0.5 1").map { [$0.red, $0.green, $0.blue] } == [0, 0.5, 1])
        #expect(SceneOptions.colour("  1   1 1 ") != nil)
        for text in ["", "1 1", "1 1 1 1", "a b c", "0 0 1.01", "-0.1 0 0", "nan 0 0"] {
            #expect(SceneOptions.colour(text) == nil, "\(text)")
        }
    }
}

@Suite(.serialized) struct IncrementFourHostTests {
    /// Starts the test host with these arguments, loads the scratch item and hands over the hello too.
    private func withHost(extra: [String] = [], faults: [String] = [], width: Int = 256, height: Int = 160, fps: Double = 60,
                          muted: Bool = true, options: SceneOptions = SceneOptions(),
                          _ body: (SceneHostClient, Recorder, HelloEvent, LoadedEvent, URL) async throws -> Void) async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let client = SceneHostClient(configuration: TestSupport.configuration(faults: faults, extra: extra),
                                     deliveryQueue: DispatchQueue(label: "test.delivery"))
        let recorder = Recorder()
        recorder.attach(to: client)
        do {
            let hello = try await client.start()
            let loaded = try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: width, height: height,
                                                              fps: fps, muted: muted, options: options))
            try await body(client, recorder, hello, loaded, scratch.item)
        } catch {
            await client.terminate()
            throw error
        }
        await client.terminate()
    }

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

    @Test func aHostThatTakesEverythingSaysSoAndOneThatTakesNothingToo() async throws {
        try await withHost { _, _, hello, _, _ in
            #expect(hello.takes == HostTake.all)
            #expect(hello.minimumRate == nil && hello.maximumRate == nil)
        }
        try await withHost(extra: ["--takes", "none", "--rate-range", "0.5-2"]) { client, recorder, hello, _, _ in
            #expect(hello.takes == [])
            #expect(hello.minimumRate == 0.5 && hello.maximumRate == 2)
            // Every optional request is refused with the reason, and the scene goes on.
            #expect(await refusal { try await client.setVolume(0.5) } == "this host does not take setVolume")
            #expect(await refusal { try await client.setRate(2) } == "this host does not take setRate")
            #expect(await refusal { try await client.setOptions(SceneOptions(flip: true)) } == "this host does not take flip")
            #expect(await refusal { try await client.setOptions(SceneOptions(scaling: .fit, scale: 0.5, fps: 30)) }
                == "this host does not take scaling, scale, fps")
            #expect(await refusal { try await client.setMuted(false) }?.contains("does not take setMuted") == true)
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters == [red, green, blue, white])
        }
        try await withHost(extra: ["--takes", "setVolume,fps"]) { client, _, hello, _, _ in
            #expect(hello.takes == ["setVolume", "fps"])
            try await client.setVolume(0.5)
            #expect(await refusal { try await client.setOptions(SceneOptions(flip: true)) } == "this host does not take flip")
        }
    }

    /// The yellow square of the test host is as bright as the volume.
    @Test func setVolumeChangesTheLoudnessOfARunningScene() async throws {
        try await withHost(muted: false, options: SceneOptions(volume: 0.2)) { client, recorder, _, _, _ in
            recorder.sampleAlso([(128, 80)])
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.extra[0] == PixelRGBA(51, 51, 0), "the load said 0.2: \(String(describing: recorder.frames.last?.extra))")
            let before = try #require(recorder.frames.last)

            try await client.setVolume(0.6)
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.extra[0] == PixelRGBA(153, 153, 0) })
            let after = try #require(recorder.frames.last)
            #expect(after.generation == before.generation && after.number > before.number, "nothing was loaded again")

            // A resize loads again inside the host and keeps the level.
            try await client.resize(width: 128, height: 96)
            recorder.sampleAlso([(64, 48)])
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.extra[0] == PixelRGBA(153, 153, 0))
        }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        _ = try await client.start()
        #expect(await refusal { try await client.setVolume(0.5) } == "no scene is loaded")
        #expect(await refusal { try await client.setRate(2) } == "no scene is loaded")
        #expect(await refusal { try await client.setOptions(SceneOptions(flip: true)) } == "no scene is loaded")
        await client.terminate()
    }

    /// The scene clock of the frames runs at the rate, from where it was.
    @Test func setRateChangesHowFastTheSceneClockRuns() async throws {
        try await withHost { client, recorder, _, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 5 })
            try await client.setRate(4)
            let start = try #require(recorder.frames.last)
            let began = Date()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let end = try #require(recorder.frames.last)
            let wall = Date().timeIntervalSince(began)
            let ratio = (end.time - start.time) / wall
            #expect(ratio > 3.2 && ratio < 4.6, "the clock ran \(ratio) times as fast as the wall clock")
            #expect(end.generation == start.generation, "nothing was loaded again")

            try await client.setRate(0.25)
            try await Task.sleep(nanoseconds: 100_000_000)
            let slowStart = try #require(recorder.frames.last)
            let slowBegan = Date()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let slowEnd = try #require(recorder.frames.last)
            let slow = (slowEnd.time - slowStart.time) / Date().timeIntervalSince(slowBegan)
            #expect(slow > 0.18 && slow < 0.32, "\(slow)")
            #expect(slowStart.time >= end.time, "the clock never goes back")

            // A resize keeps the rate, as it keeps the clock.
            try await client.resize(width: 128, height: 96)
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            let resized = try #require(recorder.frames.first)
            let resizedBegan = Date()
            try await Task.sleep(nanoseconds: 800_000_000)
            let later = try #require(recorder.frames.last)
            let kept = (later.time - resized.time) / Date().timeIntervalSince(resizedBegan)
            #expect(kept > 0.15 && kept < 0.35, "\(kept)")
        }
        // A load can say the rate, and a host with limits refuses what is outside them.
        try await withHost(extra: ["--rate-range", "0.5-2"], options: SceneOptions(rate: 2)) { client, recorder, _, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 5 })
            let first = try #require(recorder.frames.last)
            let began = Date()
            try await Task.sleep(nanoseconds: 800_000_000)
            let last = try #require(recorder.frames.last)
            let ratio = (last.time - first.time) / Date().timeIntervalSince(began)
            #expect(ratio > 1.6 && ratio < 2.4, "\(ratio)")
            let text = await refusal { try await client.setRate(3) }
            #expect(text?.contains("outside 0.5...2.0") == true, "\(text ?? "accepted")")
        }
    }

    /// The samples of the newest frame that fits, taken on a frame where none of them is under
    /// the moving black bar of the pattern.
    private func picture(_ recorder: Recorder, _ count: Int,
                         where fits: @escaping @Sendable ([PixelRGBA]) -> Bool) async -> [PixelRGBA] {
        let black = PixelRGBA(0, 0, 0)
        @Sendable func find() -> [PixelRGBA]? {
            recorder.frames.last { $0.extra.count == count && !$0.extra.contains(black) && fits($0.extra) }?.extra
        }
        _ = await TestSupport.waitUntil(timeout: 5) { find() != nil }
        return find() ?? recorder.frames.last?.extra ?? []
    }

    /// A scene of 200x50 in an output of 256x160: where the pattern lands for each mode.
    @Test func scalingPutsTheSceneIntoTheOutputAndTheBarsHaveTheBackgroundColour() async throws {
        try await withHost(extra: ["--scene-size", "200x50"], options: SceneOptions(scaling: .fit, background: "0 0 1")) { client, recorder, _, loaded, _ in
            #expect(loaded.sceneWidth == 200 && loaded.sceneHeight == 50)
            // fit: 256x64 in the middle, rows 48 to 111. Above and below: the background.
            recorder.sampleAlso([(10, 10), (10, 150), (10, 60), (250, 60), (10, 100), (250, 100)])
            var extra = await picture(recorder, 6) { $0[0] == blue }
            #expect(extra == [blue, blue, red, green, blue, white], "bars of the background colour around the whole pattern: \(extra)")
            let generation = try #require(recorder.frames.last?.generation)

            // stretch: the pattern fills the output.
            try await client.setOptions(SceneOptions(scaling: .stretch))
            extra = await picture(recorder, 6) { $0[0] == red }
            #expect(extra == [red, blue, red, green, blue, white], "\(extra)")

            // center: 200x50 pixels in the middle (columns 28 to 227, rows 55 to 104), a new background.
            try await client.setOptions(SceneOptions(scaling: .center, background: "1 1 0"))
            recorder.sampleAlso([(10, 80), (250, 80), (128, 20), (40, 60), (220, 60), (40, 100), (220, 100)])
            let yellow = PixelRGBA(255, 255, 0)
            extra = await picture(recorder, 7) { $0[0] == yellow }
            #expect(extra == [yellow, yellow, yellow, red, green, blue, white], "the background around the scene: \(extra)")

            // fill: the scene covers the output, cropped left and right (640x160 around the middle).
            try await client.setOptions(SceneOptions(scaling: .fill))
            recorder.sampleAlso([(10, 10), (250, 10), (10, 150), (250, 150)])
            extra = await picture(recorder, 4) { $0[0] == red }
            #expect(extra == [red, green, blue, white], "\(extra)")
            #expect(recorder.frames.last?.generation == generation, "the options changed in the running scene: no new pool")
        }
    }

    @Test func flipMirrorsThePictureAndScaleWidensTheBar() async throws {
        try await withHost(options: SceneOptions(flip: true)) { client, recorder, _, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters == [green, red, white, blue], "mirrored left to right")
            let mirrored = try #require(recorder.frames.last)
            // The bar runs from the right now.
            let expected = 256 - 8 - Recorder.expectedBarX(frame: mirrored.number, width: 256)
            #expect(mirrored.barX == expected, "\(String(describing: mirrored.barX)) for frame \(mirrored.number)")

            try await client.setOptions(SceneOptions(flip: false))
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.quarters == [red, green, blue, white] })
            #expect(recorder.frames.last?.generation == mirrored.generation)
        }
        // Scale: the bar of a picture drawn with half the pixels is twice as wide.
        try await withHost(options: SceneOptions(scale: 0.5)) { client, recorder, _, _, item in
            let width = LockedValue(0)
            recorder.setFrameHook { frame in width.set(Self.barWidth(frame.surface)) }
            #expect(await TestSupport.waitUntil(timeout: 5) { width.get() == 16 }, "bar width \(width.get())")
            try await client.setOptions(SceneOptions(scale: 1))
            #expect(await TestSupport.waitUntil(timeout: 5) { width.get() == 8 }, "bar width \(width.get())")
            // In a resize too.
            try await client.resize(width: 256, height: 160, scale: 0.25)
            #expect(await TestSupport.waitUntil(timeout: 5) { width.get() == 32 }, "bar width \(width.get())")
            _ = item
        }
    }

    /// Black pixels in row 2, counted from the first one.
    private static func barWidth(_ surface: IOSurfaceRef) -> Int {
        guard IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return -1 }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let width = IOSurfaceGetWidth(surface)
        let row = IOSurfaceGetBaseAddress(surface).advanced(by: 2 * IOSurfaceGetBytesPerRow(surface))
            .assumingMemoryBound(to: UInt32.self)
        var count = 0
        for x in 0..<width where row[x] & 0x00FF_FFFF == 0 { count += 1 }
        return count
    }

    /// A new frame rate through setOptions needs no load: same pool, the numbers go on.
    @Test func theFrameRateChangesWithoutANewLoad() async throws {
        try await withHost(fps: 60) { client, recorder, _, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 10 })
            let before = try #require(recorder.frames.last)
            try await client.setOptions(SceneOptions(fps: 10))
            try await Task.sleep(nanoseconds: 300_000_000)
            recorder.clearFrames()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let slow = recorder.frames
            #expect(slow.count >= 15 && slow.count <= 25, "\(slow.count) frames in 2 s at 10 per second")
            #expect(slow.allSatisfy { $0.generation == before.generation })
            #expect((slow.first?.number ?? 0) > before.number)

            let text = await refusal { try await client.setOptions(SceneOptions(fps: 500)) }
            #expect(text?.contains("outside 1...240") == true, "\(text ?? "accepted")")
            // A resize keeps the rate that was set.
            try await client.resize(width: 128, height: 96)
            try await Task.sleep(nanoseconds: 300_000_000)
            recorder.clearFrames()
            try await Task.sleep(nanoseconds: 2_000_000_000)
            #expect(recorder.frames.count >= 15 && recorder.frames.count <= 25, "\(recorder.frames.count)")
        }
    }

    /// An engine that draws on demand: after a few frames nothing changes, no frame is published,
    /// and the host says so in `stats` instead of going silent.
    @Test func aStillSceneCountsItsTicksAsUnchanged() async throws {
        try await withHost(faults: ["still-after-frames=4"], fps: 30) { client, recorder, _, _, _ in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 4 })
            try await Task.sleep(nanoseconds: 4_200_000_000)
            #expect(recorder.frames.count == 4, "no frame after the picture stopped changing: \(recorder.frames.count)")
            let stats = recorder.stats
            // The runtime looks once a second whether a line is due, so the first one can take
            // up to two seconds; from then on there is one every second.
            #expect(stats.count >= 3, "lines keep coming while nothing is drawn: \(stats.count)")
            let counts = stats.map(\.unchanged)
            #expect(counts == counts.sorted() && (counts.last ?? 0) > 60, "\(counts)")
            #expect((stats.last?.frames ?? 0) == 4 && (stats.last?.skipped ?? 1) == 0)
            #expect(recorder.exit == nil, "the client does not take a still scene for a hung host")
            // The clock goes on, and a load starts the count again.
            #expect((stats.last?.time ?? 0) > 2.5)
            _ = client
        }
        // A host that draws every tick never writes the field.
        try await withHost(fps: 30) { _, recorder, _, _, _ in
            try await Task.sleep(nanoseconds: 2_300_000_000)
            #expect(!recorder.stats.isEmpty && recorder.stats.allSatisfy { $0.unchanged == 0 })
        }
    }

    /// What the colleague saw through the client: now the number arrives as sent and is refused.
    @Test func aStartTimeBeyondTheLimitIsRefusedByTheHost() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        _ = try await client.start()
        for time in [1.7e308, 2_000_000_000] {
            do {
                try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, startTime: time))
                Issue.record("a start time of \(time) was accepted")
            } catch SceneHostClientError.loadFailed(let report) {
                #expect(report.error?.contains("above the limit of 1000000000 s") == true, "\(report.error ?? "")")
            }
        }
        // The largest one that is allowed still loads.
        try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, startTime: 1_000_000_000))
        await client.terminate()
    }
}

/// A value shared between a frame handler and the test.
final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.withLock { value } }
    func set(_ new: Value) { lock.withLock { value = new } }
}
