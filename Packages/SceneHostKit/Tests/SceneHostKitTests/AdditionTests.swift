import Foundation
import IOSurface
import QuartzCore
import SceneHostKit
import Testing

/// The optional parts added to protocol v1 for the agent: `setMuted`, `time` in `load`, `reload`
/// in the reply to `setProperties`, and the host leaving when its client process dies.
@Suite struct AdditionCodecTests {
    @Test func setMutedTravelsAsOneBoolean() throws {
        #expect(ProtocolCodec.encode(request: .setMuted(false), seq: 7) == #"{"muted":false,"seq":7,"type":"setMuted"}"#)
        let decoded = try ProtocolCodec.decodeRequest(#"{"seq":8,"type":"setMuted","muted":true}"#)
        #expect(decoded.seq == 8)
        #expect(decoded.request == .setMuted(true))
        #expect(throws: ProtocolError.missingField("muted")) { try ProtocolCodec.decodeRequest(#"{"seq":9,"type":"setMuted"}"#) }
        #expect(throws: ProtocolError.badField("muted")) { try ProtocolCodec.decodeRequest(#"{"seq":9,"type":"setMuted","muted":1}"#) }
    }

    @Test func theStartOfTheSceneClockIsOptional() throws {
        var parameters = LoadParameters(item: "/items/a", assets: nil, width: 64, height: 64)
        // Left out at 0, so a host that does not know the field sees the line it always saw.
        #expect(!ProtocolCodec.encode(request: .load(parameters), seq: 1).contains("\"time\""))
        #expect(try ProtocolCodec.decodeRequest(ProtocolCodec.encode(request: .load(parameters), seq: 1)).request == .load(parameters))

        parameters.startTime = 123.5
        let line = ProtocolCodec.encode(request: .load(parameters), seq: 2)
        #expect(line.contains(#""time":123.5"#))
        #expect(try ProtocolCodec.decodeRequest(line).request == .load(parameters))

        #expect(throws: ProtocolError.badField("time")) {
            try ProtocolCodec.decodeRequest(#"{"seq":3,"type":"load","item":"/i","width":64,"height":64,"time":-1}"#)
        }
        #expect(throws: ProtocolError.badField("time")) {
            try ProtocolCodec.decodeRequest(#"{"seq":3,"type":"load","item":"/i","width":64,"height":64,"time":"soon"}"#)
        }
    }

    @Test func aReplyNamesWhatOnlyALoadCanShow() throws {
        let plain = ReplyEvent(seq: 4, ok: true)
        #expect(ProtocolCodec.encode(event: .reply(plain)) == #"{"ok":true,"seq":4,"type":"reply"}"#)
        #expect(try ProtocolCodec.decodeEvent(#"{"type":"reply","seq":4,"ok":true}"#) == .reply(plain))

        let reload = ReplyEvent(seq: 5, ok: true, reload: ["size", "text"])
        let line = ProtocolCodec.encode(event: .reply(reload))
        #expect(line == #"{"ok":true,"reload":["size","text"],"seq":5,"type":"reply"}"#)
        #expect(try ProtocolCodec.decodeEvent(line) == .reply(reload))
        #expect(throws: ProtocolError.badField("reload")) { try ProtocolCodec.decodeEvent(#"{"type":"reply","seq":5,"ok":true,"reload":[1]}"#) }
    }
}

@Suite(.serialized) struct AdditionHostTests {
    static let yellow = PixelRGBA(255, 255, 0)

    /// The test host draws a yellow square in the middle of the picture while its sound is on.
    @Test func setMutedSwitchesTheSoundOfARunningScene() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            recorder.sampleAlso([(128, 80)])
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.allSatisfy { $0.extra[0] != Self.yellow }, "muted is the default of a load")
            let before = try #require(recorder.frames.last)

            try await client.setMuted(false)
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.extra[0] == Self.yellow })
            let unmuted = try #require(recorder.frames.last)
            // The scene went on: same pool, the frame numbers and the clock continue.
            #expect(unmuted.generation == before.generation)
            #expect(unmuted.number > before.number && unmuted.time > before.time)

            // A resize loads again inside the host and keeps the switch.
            try await client.resize(width: 128, height: 96)
            recorder.sampleAlso([(64, 48)])
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.extra[0] == Self.yellow)

            try await client.setMuted(true)
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last.map { $0.extra[0] != Self.yellow } ?? false })
        }
    }

    @Test func aLoadCanStartWithTheSoundOn() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test.delivery"))
        let recorder = Recorder()
        recorder.attach(to: client)
        recorder.sampleAlso([(128, 80)])
        _ = try await client.start()
        try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 256, height: 160, fps: 60, muted: false))
        #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
        #expect(recorder.frames.last?.extra[0] == Self.yellow)
        await client.terminate()
    }

    @Test func setMutedNeedsASceneAndAnEngineThatCan() async throws {
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test"))
        _ = try await client.start()
        do {
            try await client.setMuted(false)
            Issue.record("should have failed")
        } catch SceneHostClientError.requestFailed(let text) {
            #expect(text == "no scene is loaded")
        }
        await client.terminate()

        // An engine without live sound control refuses; the client then loads again (the agent does).
        try await withLoadedHost(faults: ["no-set-muted"]) { client, recorder, _, _ in
            do {
                try await client.setMuted(false)
                Issue.record("should have failed")
            } catch SceneHostClientError.requestFailed(let text) {
                #expect(text.contains("refuse setMuted"), "\(text)")
            }
            // The host is still there and still draws.
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
        }
    }

    /// "bottomright" of the test host stands for a property an engine reads only while it loads.
    @Test func aPropertyOnlyALoadCanShowIsNamedInTheReply() async throws {
        try await withLoadedHost { client, recorder, _, item in
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters == [red, green, blue, white])

            // A property the running scene shows: nothing to load again.
            #expect(try await client.setProperties(["topleft": "0 1 1"]) == [])
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.quarters[0] == PixelRGBA(0, 255, 255) })

            // One it cannot show: taken, named, and the picture is as it was.
            #expect(try await client.setProperties(["bottomright": "0 0 0.4", "topleft": "1 1 0"]) == ["bottomright"])
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 4 })
            #expect(recorder.frames.last?.quarters == [PixelRGBA(255, 255, 0), green, blue, white])

            // After a load with the values in force it shows.
            try await client.load(LoadParameters(item: item.path, assets: nil, width: 256, height: 160, fps: 60,
                                                 properties: ["bottomright": "0 0 0.4", "topleft": "1 1 0"]))
            recorder.clearFrames()
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
            #expect(recorder.frames.last?.quarters == [PixelRGBA(255, 255, 0), green, blue, PixelRGBA(0, 0, 102)])
        }
    }

    @Test func theSceneClockStartsWhereTheLoadSays() async throws {
        let scratch = try TestSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let client = SceneHostClient(configuration: TestSupport.configuration(), deliveryQueue: DispatchQueue(label: "test.delivery"))
        let recorder = Recorder()
        recorder.attach(to: client)
        _ = try await client.start()
        try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, fps: 60, startTime: 1000))
        #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 5 })
        let first = try #require(recorder.frames.first)
        #expect(first.number == 1)
        #expect(first.time >= 1000 && first.time < 1002, "\(first.time)")
        let times = recorder.frames.map(\.time)
        #expect(times == times.sorted())

        // A load without the field starts at 0 again, as before.
        try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: 64, height: 64, fps: 60))
        recorder.clearFrames()
        #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 3 })
        #expect((recorder.frames.last?.time ?? 99) < 5)
        await client.terminate()
    }

    /// The end of standard input is what normally ends a host. This host's input is held open by
    /// the test, and its parent (a shell) is killed: the host must leave all the same.
    @Test func theHostLeavesWhenItsParentDiesEvenWithItsInputOpen() async throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The host inherits the shell's standard input (the pipe below) through descriptor 3; a
        // background job would otherwise read from /dev/null and see the end of input at once.
        shell.arguments = ["-c", "exec 3<&0; \"$0\" --surface-transport global-id <&3 >/dev/null 2>&1 & echo $!; sleep 60",
                           TestSupport.testHost.path]
        let input = Pipe(), output = Pipe()
        shell.standardInput = input
        shell.standardOutput = output
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        defer { try? input.fileHandleForWriting.close() }

        var text = ""
        let deadline = Date().addingTimeInterval(10)
        while !text.contains("\n"), Date() < deadline {
            let data = output.fileHandleForReading.availableData
            if data.isEmpty { break }
            text += String(decoding: data, as: UTF8.self)
        }
        let host = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), "the shell printed \"\(text)\"")
        defer { kill(host, SIGKILL) }
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(kill(host, 0) == 0, "the host runs while its parent lives and its input is open")

        kill(shell.processIdentifier, SIGKILL)
        #expect(await TestSupport.waitUntil(timeout: 5) { TestSupport.processIsGone(host) },
                "the host must leave when its parent is gone, although nobody closed its input")
    }
}

/// What keeps a scene running when something outside the client holds a surface of the pool
/// (measured with a screen capture of the agent's window; see the agent's NOTES.md).
@Suite(.serialized) struct PoolExhaustionTests {
    final class Surfaces: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [IOSurfaceRef] = []
        func note(_ surface: IOSurfaceRef) { lock.withLock { if !list.contains(where: { $0 === surface }) { list.append(surface) } } }
        var all: [IOSurfaceRef] { lock.withLock { list } }
    }

    @Test func theLayerCanGiveUpItsMarkOnTheFrameBefore() throws {
        let a = try #require(SceneSurface.make(width: 16, height: 16)), b = try #require(SceneSurface.make(width: 16, height: 16))
        let c = try #require(SceneSurface.make(width: 16, height: 16))
        let layer = SceneSurfaceLayer()
        #expect(layer.keepsPreviousFrame)
        layer.show(surface: a)
        layer.show(surface: b)
        #expect(IOSurfaceIsInUse(a) && IOSurfaceIsInUse(b), "the frame on display and the one before it are marked")

        layer.keepsPreviousFrame = false
        #expect(!IOSurfaceIsInUse(a) && IOSurfaceIsInUse(b), "the mark on the frame before is given up at once")
        layer.show(surface: c)
        #expect(!IOSurfaceIsInUse(a) && !IOSurfaceIsInUse(b) && IOSurfaceIsInUse(c), "only the frame on display is marked")

        layer.keepsPreviousFrame = true
        layer.show(surface: a)
        #expect(IOSurfaceIsInUse(a) && IOSurfaceIsInUse(c) && !IOSurfaceIsInUse(b))
        layer.clear()
        #expect(!IOSurfaceIsInUse(a) && !IOSurfaceIsInUse(b) && !IOSurfaceIsInUse(c))
        CATransaction.flush()
    }

    /// With every surface of the pool in use the host cannot draw; the client says for how long.
    @Test func theClientSaysForHowLongThePoolHasBeenExhausted() async throws {
        try await withLoadedHost { client, recorder, _, _ in
            let surfaces = Surfaces()
            recorder.setFrameHook { surfaces.note($0.surface) }
            #expect(await TestSupport.waitUntil(timeout: 5) { surfaces.all.count == 3 }, "a pool of three")
            #expect(client.statistics.poolExhaustedSeconds == 0)

            // Marked from outside, like a screen capture does with the surface it captured.
            let held = surfaces.all
            for surface in held { IOSurfaceIncrementUseCount(surface) }
            #expect(await TestSupport.waitUntil(timeout: 5) { client.statistics.poolExhaustedSeconds > 0.5 })
            recorder.clearFrames()
            try await Task.sleep(nanoseconds: 500_000_000)
            #expect(recorder.frames.count <= 1, "no surface to draw into: \(recorder.frames.count) frames")
            // The host keeps writing its stats line (once a second while it cannot draw) and counts
            // the ticks that produced no frame.
            #expect(await TestSupport.waitUntil(timeout: 5) { (recorder.stats.last?.skipped ?? 0) > 10 },
                    "skipped: \(recorder.stats.last?.skipped ?? 0)")

            for surface in held { IOSurfaceDecrementUseCount(surface) }
            #expect(await TestSupport.waitUntil(timeout: 5) { client.statistics.poolExhaustedSeconds == 0 })
            #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count > 10 }, "frames arrive again")
        }
    }
}
