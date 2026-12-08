import AppKit
import Foundation
import IOSurface
import QuartzCore
import SceneHostKit
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// Regression tests for the review of increment 3, on the scene renderer with `scenehost-test`.
/// Part of the serialized suite: one host at a time.
extension SceneRendererTests {
    /// The bottom-right quarter of the frame on display. The bar of the test pattern is 8 pixels
    /// wide; in a picture that stands it may sit on one sample, never on both.
    private func bottomRight(_ layers: SceneLayers) -> RGB? {
        [layers.livePixel(0.8, 0.8), layers.livePixel(0.92, 0.92)].compactMap { $0 }.first { $0 != .black }
    }

    private func reloadPayloads(_ item: TestSceneItem, _ value: String) throws -> (changed: PropertyPayload, all: PropertyPayload) {
        var properties = PropertySet(item: item.item)
        let changed = try properties.apply(["bottomright": .string(value)], replacing: false).get()
        return (properties.payload(names: changed), properties.payload())
    }

    // MARK: A pause or a hold while the scene is loaded again (high)

    /// The case of the review: a property only a load can show, and the owner pauses while the
    /// host is loading. The pause used to be queued behind the load and left the host paused
    /// with no frame of the new load; after that nothing reached the host any more: resume did
    /// nothing, and the status said it was running.
    @Test func aPauseDuringAReloadIsCarriedOutAfterItAndResumeWorks() async throws {
        let item = try TestSceneItem()
        // Every load of this host takes 1.2 s, also the one that applies "bottomright".
        let (renderer, layers) = try await started(item.configuration(faults: ["slow-load=1200"]))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid
        let payloads = try reloadPayloads(item, "1 1 0")

        let reload = Task { @MainActor in try await renderer.applyProperties(changed: payloads.changed, all: payloads.all) }
        try await Task.sleep(nanoseconds: 400_000_000)
        renderer.pause(keepPicture: true)
        #expect(!renderer.isAdvancing)
        try await reload.value

        // Paused, and on a picture of the new load, not the old one.
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "paused" }, "\(String(describing: renderer.status.scene?.host))")
        #expect(await sceneWait(timeout: 3) { bottomRight(layers) == .yellow }, "\(String(describing: bottomRight(layers)))")
        try await Task.sleep(nanoseconds: 400_000_000)
        let standing = try scene(renderer).frames
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(try scene(renderer).frames == standing, "a paused host draws nothing")
        #expect(!renderer.isAdvancing)

        renderer.resume()
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > standing + 20 },
                "frames stood at \(standing) after resume: \(String(describing: renderer.status.scene))")
        #expect(renderer.isAdvancing && renderer.failure == nil)
        #expect(await shows(layers, [.red, .green, .blue, .yellow]))
        // And again, to be sure the renderer and the host agree from here on.
        renderer.pause(keepPicture: true)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        renderer.resume()
        let again = try scene(renderer).frames
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > again + 20 })
        #expect(try scene(renderer).hostPid == pid && scene(renderer).hostStarts == 1, "the same host all along")
        await end(renderer)
    }

    /// The second case of the review: covered (or locked) during the reload and uncovered again
    /// before the hold threshold.
    @Test func aHoldAndItsEndDuringAReloadLeaveTheScenePlaying() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(faults: ["slow-load=1200"], idleSeconds: 30))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let payloads = try reloadPayloads(item, "1 1 0")
        let reload = Task { @MainActor in try await renderer.applyProperties(changed: payloads.changed, all: payloads.all) }
        try await Task.sleep(nanoseconds: 300_000_000)
        renderer.pause(keepPicture: false)
        try await Task.sleep(nanoseconds: 300_000_000)
        renderer.resume()
        try await reload.value
        #expect(await shows(layers, [.red, .green, .blue, .yellow]), "\(String(describing: quarters(layers)))")
        let frames = try scene(renderer).frames
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > frames + 30 },
                "frames stood at \(frames): \(String(describing: renderer.status.scene))")
        #expect(try scene(renderer).host == "running" && renderer.isAdvancing && renderer.failure == nil)

        // The order the review ran into: covered during the load, uncovered after its reply.
        // The hold used to be queued behind the load; the host was then paused with no frame of
        // the new load, and the resume was held back for good.
        let second = try reloadPayloads(item, "0 0 1")
        let again = Task { @MainActor in try await renderer.applyProperties(changed: second.changed, all: second.all) }
        try await Task.sleep(nanoseconds: 300_000_000)
        renderer.pause(keepPicture: false)
        try await again.value
        try await Task.sleep(nanoseconds: 300_000_000)
        renderer.resume()
        #expect(await shows(layers, [.red, .green, .blue, .blue]), "\(String(describing: quarters(layers)))")
        let later = try scene(renderer).frames
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > later + 30 },
                "frames stood at \(later): \(String(describing: renderer.status.scene))")
        #expect(try scene(renderer).hostStarts == 1 && renderer.isAdvancing && renderer.failure == nil)
        await end(renderer)
    }

    /// The sound switch of a host without `setMuted` goes through the same load.
    @Test func aPauseDuringASoundSwitchByReloadIsCarriedOutAfterIt() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(faults: ["no-set-muted", "slow-load=1200"]))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let switching = Task { @MainActor in try await renderer.setMuted(false) }
        try await Task.sleep(nanoseconds: 400_000_000)
        renderer.pause(keepPicture: true)
        guard case .reloaded = try await switching.value else {
            Issue.record("expected a reload")
            await end(renderer)
            return
        }
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "paused" })
        #expect(await sceneWait(timeout: 3) { layers.livePixel(0.5, 0.5) == .yellow }, "paused on a picture with the sound mark")
        let standing = try scene(renderer).frames
        renderer.resume()
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > standing + 20 })
        #expect(renderer.failure == nil)
        await end(renderer)
    }

    // MARK: The idle end and a reload (medium)

    /// The hold threshold used to end the host in the middle of the reload: the request then
    /// answered "nothing was changed" although the renderer had taken the value, and the next
    /// host drew it.
    @Test func theIdleEndWaitsForAReloadAndTheValueIsKept() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["slow-load=1500"], idleSeconds: 0.5)
        configuration.keptPictureDimension = 160
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        // Locked: held without a picture, the host paused, the threshold running.
        renderer.pause(keepPicture: false)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })

        // The load takes three times the threshold.
        let payloads = try reloadPayloads(item, "0 0 1")
        try await renderer.applyProperties(changed: payloads.changed, all: payloads.all)
        #expect(renderer.failure == nil)
        #expect(try scene(renderer).hostEndsWhileHeld == 0 && scene(renderer).hostStarts == 1, "the host was not ended under the request")
        #expect(renderer.properties["bottomright"] == .string("0 0 1"))

        // Afterwards the threshold applies as before, and the kept picture is one of the new load.
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "ended" })
        #expect(try scene(renderer).hostEndsWhileHeld == 1)
        let kept = [layers.picturePixel(0.8, 0.8), layers.picturePixel(0.92, 0.92)].compactMap { $0 }
        #expect(kept.contains { $0.isClose(to: .blue, tolerance: 12) }, "\(kept)")

        renderer.resume()
        #expect(await shows(layers, [.red, .green, .blue, .blue], timeout: 10), "\(String(describing: quarters(layers)))")
        #expect(try scene(renderer).hostStarts == 2)
        await end(renderer)
    }

    /// A reload that fails refuses the request as a whole: the values the next host would load
    /// are the ones from before, which is what the session keeps and saves.
    @Test func aReloadThatFailsPutsTheValuesBack() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(faults: ["slow-load=1200"]))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid
        let payloads = try reloadPayloads(item, "0 0 1")
        let reload = Task { @MainActor () -> String in
            do {
                try await renderer.applyProperties(changed: payloads.changed, all: payloads.all)
                return "applied"
            } catch let error as RendererError {
                return error.description
            } catch {
                return "\(error)"
            }
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        kill(pid, SIGKILL)
        let outcome = await reload.value
        #expect(outcome.hasPrefix("loading the scene again failed: the scene host is gone: crashed with signal 9"), "\(outcome)")
        #expect(renderer.properties["bottomright"] == .string("1 1 1"), "\(String(describing: renderer.properties["bottomright"]))")
        #expect(renderer.failure != nil, "the host is gone: the session rebuilds the renderer")
        await end(renderer)
    }

    /// The idle timer is not the only thing that ends a held host: the held budget does too.
    @Test func aHostIsNotShedWhileASceneIsLoadedAgain() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(faults: ["slow-load=1200"], idleSeconds: 60))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        renderer.pause(keepPicture: false)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        let payloads = try reloadPayloads(item, "0 0 1")
        let reload = Task { @MainActor in try await renderer.applyProperties(changed: payloads.changed, all: payloads.all) }
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(!renderer.shedHeldLoad(reason: "test"), "not while the request waits for the host")
        #expect(try scene(renderer).hostPid > 0)
        try await reload.value
        #expect(await sceneWait(timeout: 6) { renderer.status.scene?.host == "paused" })
        #expect(renderer.shedHeldLoad(reason: "test"), "afterwards as before")
        #expect(try scene(renderer).host == "ended")
        await end(renderer)
    }

    // MARK: A host that is alive and shows nothing

    /// A scene that was loaded again must show a frame of the new load within the first-frame
    /// limit; otherwise the renderer fails instead of holding every later pause and resume back.
    @Test func aReloadWithoutAFrameIsAFailure() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["frames-fail-from-load=2"])
        configuration.firstFrameTimeout = 1
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        var reported = 0
        renderer.setFailureHandler { reported += 1 }
        let payloads = try reloadPayloads(item, "0 0 1")
        try await renderer.applyProperties(changed: payloads.changed, all: payloads.all)
        #expect(renderer.failure == nil, "the load itself succeeded")
        #expect(await sceneWait(timeout: 5) { renderer.failure != nil })
        #expect(renderer.failure == "the scene was loaded again, but no frame of it arrived within 1 s", "\(String(describing: renderer.failure))")
        #expect(reported == 1 && renderer.status.health == "failed" && !renderer.isAdvancing)
        await end(renderer)
    }

    /// A host that keeps answering and writing its lines and draws nothing while it should play
    /// (here: every frame fails after the thirtieth) is a failure after the stall limit.
    @Test func aHostThatPlaysAndShowsNothingIsAFailure() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["frames-fail-after=30"])
        configuration.stallTimeout = 1.5
        let renderer = SceneRenderer(configuration: configuration)
        var reported = 0
        renderer.setFailureHandler { reported += 1 }
        _ = try await renderer.prepare()
        renderer.resume()
        let start = Date()
        #expect(await sceneWait(timeout: 10) { renderer.failure != nil }, "\(String(describing: renderer.status.scene))")
        let failure = try #require(renderer.failure)
        #expect(failure.hasPrefix("the scene host has shown no frame for ") && failure.hasSuffix(" s although the scene should be playing"), "\(failure)")
        #expect(Date().timeIntervalSince(start) > 1.5)
        #expect(reported == 1 && renderer.status.health == "failed")
        let shown = try scene(renderer).frames
        #expect(shown >= 1 && shown <= 30, "\(shown) frames before every frame failed")
        await end(renderer)
    }

    /// The same host held is not a failure: nothing is expected of it.
    @Test func aHeldHostThatShowsNothingIsNotAStall() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration()
        configuration.stallTimeout = 1
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 3_200_000_000)
        await renderer.checkHealth()
        #expect(renderer.failure == nil)
        renderer.resume()
        let frames = try scene(renderer).frames
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > frames + 20 })
        await renderer.checkHealth()
        #expect(renderer.failure == nil)
        await end(renderer)
    }

    // MARK: A hold threshold that is too large (medium)

    /// `--scene-idle 1e12` reached the timer as it was and ended the agent with a fatal error
    /// the first time a scene was held. The options refuse it now; a value that gets here anyway
    /// is one day at most.
    @Test func aHugeHoldThresholdDoesNotEndTheProcess() async throws {
        #expect(SceneRenderer.nanoseconds(1e12) == 86_400_000_000_000)
        #expect(SceneRenderer.nanoseconds(.infinity) == 86_400_000_000_000)
        #expect(SceneRenderer.nanoseconds(-3) == 0 && SceneRenderer.nanoseconds(.nan) == 0)
        #expect(SceneRenderer.nanoseconds(0.5) == 500_000_000)

        let item = try TestSceneItem()
        var configuration = item.configuration(idleSeconds: 1e12)
        configuration.firstFrameTimeout = 1e12
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        renderer.pause(keepPicture: false)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(try scene(renderer).host == "paused" && scene(renderer).idleSeconds == 1e12)
        await end(renderer)
    }

    // MARK: The second surface mark (low)

    /// After the layer gave up its second mark it used to take it again when things had been
    /// fine for a while, although the surface was still held outside: the pool was exhausted
    /// again and the picture stood again. Now the mark is taken again only when that leaves the
    /// host a surface.
    @Test func theSecondMarkIsOnlyTakenAgainWhenTheSurfaceIsFreeAgain() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration()
        configuration.poolCalmSeconds = 1
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let layer = try #require(layers.surfaceLayer)
        #expect(layer.keepsPreviousFrame)

        let held = try #require(layers.surface)
        IOSurfaceIncrementUseCount(held)
        var released = false
        defer { if !released { IOSurfaceDecrementUseCount(held) } }
        #expect(await sceneWait(timeout: 10) { renderer.status.scene?.poolReliefs == 1 })
        #expect(!layer.keepsPreviousFrame)

        // "Fine for a while" passes five times over while the surface is still held.
        let before = try scene(renderer).frames
        for _ in 0..<26 {
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(!layer.keepsPreviousFrame, "the second mark was taken again although a surface is held outside")
        }
        let during = try scene(renderer)
        #expect(during.poolReliefs == 1, "the pool was exhausted again: \(during.poolReliefs) reliefs")
        #expect(during.frames > before + 150, "the scene stood: \(during.frames - before) frames in 5 s")

        // Let go: the mark comes back with the next figures of the host (every two seconds).
        IOSurfaceDecrementUseCount(held)
        released = true
        #expect(await sceneWait(timeout: 10) { layer.keepsPreviousFrame }, "the second mark was never taken again")
        let after = try scene(renderer).frames
        #expect(await sceneWait(timeout: 6) { (renderer.status.scene?.frames ?? 0) > after + 60 })
        #expect(try scene(renderer).poolReliefs == 1 && renderer.failure == nil)
        await end(renderer)
    }

    // MARK: The end of the process (low)

    /// When the agent ends, the tasks that would end the hosts never run. A host that hangs and
    /// ignores the end of its input (and SIGTERM) used to stay behind as an orphan.
    @Test func aHostThatCooperatesWithNothingIsKilledWhenTheProcessEnds() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["hang-after-frames=20", "ignore-eof", "ignore-term"])
        configuration.hangTimeout = 30
        let (renderer, _) = try await started(configuration)
        let pid = try scene(renderer).hostPid
        #expect(await sceneWait { (renderer.status.scene?.frames ?? 0) >= 20 })
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(SceneRenderer.liveHostCount == 1)

        // What the agent does when it ends: the sessions tear their renderers down, then this.
        renderer.teardown()
        let start = Date()
        let killed = SceneRenderer.endAllHosts(grace: 0.3)
        let elapsed = Date().timeIntervalSince(start)
        #expect(killed == 1)
        #expect(elapsed >= 0.25 && elapsed < 1.5, "took \(elapsed) s")
        #expect(await sceneWait(timeout: 2) { TestBinaries.processIsGone(pid) }, "the host is still there")
        #expect(SceneRenderer.liveHostCount == 0)
        await end(renderer)
    }

    @Test func aHostThatCooperatesEndsWithinTheGraceAndIsNotKilled() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration())
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let pid = try scene(renderer).hostPid
        renderer.teardown()
        let start = Date()
        #expect(SceneRenderer.endAllHosts(grace: 2) == 0, "it left by itself when asked")
        #expect(Date().timeIntervalSince(start) < 1.5, "and the wait ended as soon as it had")
        #expect(await sceneWait(timeout: 1) { TestBinaries.processIsGone(pid) })
        #expect(SceneRenderer.endAllHosts() == 0, "nothing left to end")
        await end(renderer)
    }

    // MARK: The memory of a host (high)

    /// A host above its memory limit is killed by the client and the renderer fails with that
    /// reason: while it plays, and while it loads (the `set` then answers with it).
    @Test func aHostOverItsMemoryLimitIsEndedWithThatReason() async throws {
        let megabyte: UInt64 = 1_048_576
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["grow-while-running=240"])
        configuration.setup.memoryLimitBytes = 100 * megabyte
        let renderer = SceneRenderer(configuration: configuration)
        var reported = 0
        renderer.setFailureHandler { reported += 1 }
        _ = try await renderer.prepare()
        renderer.resume()
        let pid = try scene(renderer).hostPid
        #expect(await sceneWait(timeout: 10) { renderer.failure != nil })
        let failure = try #require(renderer.failure)
        #expect(failure.hasPrefix("the scene host used ") && failure.hasSuffix(" MB of memory, more than the 100 MB a scene host may use, killed"), "\(failure)")
        #expect(reported == 1)
        #expect(await sceneWait(timeout: 3) { TestBinaries.processIsGone(pid) })
        await end(renderer)

        var loading = item.configuration(faults: ["grow-on-load=600"])
        loading.setup.memoryLimitBytes = 100 * megabyte
        let second = SceneRenderer(configuration: loading)
        do {
            _ = try await second.prepare()
            Issue.record("the load succeeded")
        } catch let error as RendererError {
            #expect(error.code == .rendererFailed)
            #expect(error.description.hasPrefix("the scene host is gone: used ") && error.description.contains("more than the 100 MB"), "\(error.description)")
        }
        #expect(TestBinaries.hostsOfThisProcess().isEmpty)
        await end(second)
    }
}
