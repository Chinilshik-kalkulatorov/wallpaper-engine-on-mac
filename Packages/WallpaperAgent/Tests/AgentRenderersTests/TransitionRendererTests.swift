import AppKit
import Foundation
import QuartzCore
import SceneHostKit
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// `SceneRenderer.releaseForTransition`, what a display session calls before it fades another
/// scene in over this one: when it returns, this renderer has no host process, whatever the host
/// was doing (docs/02-architecture.md, "Two scene hosts"). Against `scenehost-test`; part of the
/// serialized suite, which counts the host processes of the test process.
extension SceneRendererTests {
    private func reload(_ item: TestSceneItem, _ value: String) throws -> (changed: PropertyPayload, all: PropertyPayload) {
        var properties = PropertySet(item: item.item)
        let changed = try properties.apply(["bottomright": .string(value)], replacing: false).get()
        return (properties.payload(names: changed), properties.payload())
    }

    /// A property that only a load can show is being applied (the scene is loaded again inside
    /// the host) when the fade begins: the load is waited for, then the host ends, and the
    /// picture that stays is one of the new load.
    @Test func aReleaseForAFadeWaitsForALoadInsideTheHostAndThenEndsIt() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        var configuration = item.configuration(faults: ["slow-load=1000"])
        configuration.log = { log.append($0) }
        let (renderer, layers) = try await started(configuration)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let payloads = try reload(item, "0 1 0")
        let change = Task { @MainActor in try await renderer.applyProperties(changed: payloads.changed, all: payloads.all) }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(TestBinaries.hostsOfThisProcess().count == 1)

        let began = Date()
        let released = await renderer.releaseForTransition()
        let seconds = Date().timeIntervalSince(began)
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "the host process is gone when the call returns: \(TestBinaries.hostsOfThisProcess())")
        #expect(released, "the last frame stays as a picture to fade from")
        #expect(seconds > 0.4 && seconds < 4.5, "the load (1 s) was waited for: \(seconds) s")
        // The request that loaded the scene again got its answer.
        try await change.value
        #expect(renderer.failure == nil && renderer.properties["bottomright"] == .string("0 1 0"))
        let kept = [layers.picturePixel(0.8, 0.8), layers.picturePixel(0.92, 0.92)].compactMap { $0 }
        #expect(kept.contains { $0.isClose(to: .green, tolerance: 12) }, "the picture is of the new load: \(kept)")
        #expect(log.all.contains { $0.contains("is being loaded again inside its host") }, "\(log.all)")
        #expect(try scene(renderer).host == "ended" && scene(renderer).showsKeptPicture)

        // The new scene could not be shown: this one gets a host again and goes on.
        renderer.resume()
        #expect(await shows(layers, [.red, .green, .blue, .green], timeout: 10), "\(String(describing: quarters(layers)))")
        #expect(TestBinaries.hostsOfThisProcess().count == 1 && renderer.failure == nil)
        await end(renderer)
    }

    /// The load takes longer than the transition waits: the host is ended first, with the
    /// picture it had, and the request that was loading fails.
    @Test func aReleaseForAFadeEndsAHostWhoseLoadTakesTooLong() async throws {
        let item = try TestSceneItem()
        let log = LogLines()
        var configuration = item.configuration(faults: ["slow-load=4000"])
        configuration.transitionReloadWait = 0.4
        configuration.log = { log.append($0) }
        let renderer = SceneRenderer(configuration: configuration)
        _ = try await renderer.prepare()
        renderer.resume()
        let layers = try SceneLayers(renderer)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let payloads = try reload(item, "0 1 0")
        let change = Task { @MainActor () -> String in
            do {
                try await renderer.applyProperties(changed: payloads.changed, all: payloads.all)
                return "applied"
            } catch {
                return "\(error)"
            }
        }
        try await Task.sleep(nanoseconds: 300_000_000)

        let began = Date()
        let released = await renderer.releaseForTransition()
        let seconds = Date().timeIntervalSince(began)
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "the host process is gone when the call returns: \(TestBinaries.hostsOfThisProcess())")
        #expect(released, "the frame of before the load stays as a picture")
        #expect(seconds >= 0.35 && seconds < 3, "0.4 s of waiting, then the end of the host: \(seconds) s")
        let kept = [layers.picturePixel(0.8, 0.8), layers.picturePixel(0.92, 0.92)].compactMap { $0 }
        #expect(kept.contains { $0.isClose(to: .white, tolerance: 12) }, "the picture is the one before the load: \(kept)")
        let outcome = await change.value
        #expect(outcome != "applied" && outcome.contains("loading the scene again failed"), "\(outcome)")
        #expect(renderer.failure == nil, "ending the host for a fade is not a failure of the wallpaper")
        #expect(log.all.contains { $0.contains("did not finish within") }, "\(log.all)")
        // No frame of the load that was cut off is awaited any more.
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(renderer.failure == nil)
        await end(renderer)
    }

    /// A new size makes the host load the scene again inside itself too. That host is ended at
    /// once (nothing waits for the answer of a resize).
    @Test func aReleaseForAFadeEndsAHostThatIsResizing() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration(faults: ["slow-load=3000"]))
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        renderer.targetChanged(RenderTarget(pointWidth: 160, pointHeight: 100, scale: 1, frameRate: 60))
        try await Task.sleep(nanoseconds: 300_000_000)
        let began = Date()
        let released = await renderer.releaseForTransition()
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "the host process is gone when the call returns")
        #expect(released && Date().timeIntervalSince(began) < 2.5)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(renderer.failure == nil, "the resize that was cut off is no failure")
        await end(renderer)
    }

    /// A renderer that has failed while its host process is still there (it stopped drawing):
    /// the fade must not start the new host next to that one either.
    @Test func aReleaseForAFadeEndsTheHostOfARendererThatFailed() async throws {
        let item = try TestSceneItem()
        var configuration = item.configuration(faults: ["frames-fail-after=30"])
        configuration.stallTimeout = 1
        let (renderer, _) = try await started(configuration)
        #expect(await sceneWait(timeout: 12) { renderer.failure != nil }, "the host stopped drawing")
        #expect(TestBinaries.hostsOfThisProcess().count == 1, "and is still there")
        let released = await renderer.releaseForTransition()
        #expect(TestBinaries.hostsOfThisProcess().isEmpty, "the host process is gone when the call returns")
        #expect(!released, "a renderer that failed has nothing to go on with")
        await end(renderer)
    }

    /// Nothing special is going on: as before.
    @Test func aReleaseForAFadeEndsARunningHostAndKeepsItsLastFrame() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await started(item.configuration())
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        let released = await renderer.releaseForTransition()
        #expect(released && TestBinaries.hostsOfThisProcess().isEmpty)
        #expect(layers.picture.map { $0.width } == 320, "the picture has the frame's full size")
        // Asked again with no host: the kept picture is still what it shows.
        #expect(await renderer.releaseForTransition())
        await end(renderer)
    }
}
