import AppKit
import Foundation
import Testing
import WebKit
@testable import AgentCore
@testable import AgentRenderers
@testable import AudioCore

/// The review of round 2 of 1.0.0 at the level of the renderers: a web page is silenced apart
/// from its sound switch while it goes on, and a listener that is no longer served gets silence
/// once. Real pages in web views that are never put on screen; nothing plays (no page here has
/// a source of sound), and the hub's source is a synthetic sweep the agent writes itself.
@Suite("Round 2 review: renderers", .serialized, .showsWindows)
@MainActor
struct RoundTwoReviewRendererTests {
    private func renderer(in scratch: Scratch, options: OptionChanges = OptionChanges(), muted: Bool = false, silenced: Bool = false) throws -> WebRenderer {
        try scratch.write("item/project.json", #"{"type":"web","file":"index.html","title":"Silence"}"#)
        try scratch.write("item/index.html", """
        <!doctype html><html><head><meta charset="utf-8"></head><body>
        <audio id="a"></audio>
        <iframe id="inner" src="inner.html"></iframe>
        <script>document.getElementById('a').volume = 0.8;</script></body></html>
        """)
        try scratch.write("item/inner.html", """
        <!doctype html><html><body><audio id="b"></audio>
        <script>document.getElementById('b').volume = 0.5;</script></body></html>
        """)
        try scratch.write("item/late.html", "<!doctype html><html><body><audio id=\"c\"></audio></body></html>")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 800, height: 600)
        configuration.muted = muted
        configuration.silenced = silenced
        configuration.options = options.resolved(defaultFPS: 30)
        return WebRenderer(configuration: configuration)
    }

    private func read(_ renderer: WebRenderer, _ expression: String) async -> Any? {
        guard let text = await renderer.evaluateForTesting("JSON.stringify(\(expression))"),
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return nil }
        return value is NSNull ? nil : value
    }

    private func wait(timeout: TimeInterval = 15, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await condition()
    }

    /// The factor of the page and of its frame, and the levels its elements really have.
    private func factors(_ renderer: WebRenderer) async -> (page: Double?, frame: Double?, levels: [Double]) {
        let page = await read(renderer, "JSON.parse(window.__driftglassPlayback.state())") as? [String: Any]
        let frame = await read(renderer, "JSON.parse(window.frames[0].__driftglassPlayback.state())") as? [String: Any]
        return (page?["volume"] as? Double, frame?["volume"] as? Double,
                ((page?["levels"] as? [Double]) ?? []) + ((frame?["levels"] as? [Double]) ?? []))
    }

    @Test func aPageIsSilencedAndSoundsAgainWithoutALoadAndItsFramesFollow() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(in: scratch, options: OptionChanges(volume: 0.5))
        defer { renderer.teardown() }
        #expect(renderer.silencesApart)
        // Before the page is there it cannot be told (the session only asks after the load).
        await #expect(throws: RendererError.self) { try await renderer.setSilenced(true) }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(await wait { await read(renderer, "!!(window.frames[0] && window.frames[0].__driftglassPlayback)") as? Bool == true })
        var now = await factors(renderer)
        #expect(now.page == 0.5 && now.frame == 0.5, "the frame starts with the page's factor: \(now)")
        #expect(now.levels.contains { abs($0 - 0.4) < 0.001 } && now.levels.contains { abs($0 - 0.25) < 0.001 }, "\(now.levels)")
        let loadedAt = renderer.position
        let marker = await renderer.evaluateForTesting("window.marker = 'same page'; 'ok'")
        #expect(marker == "ok")

        // Silenced: every factor is 0, the page's own values stay, nothing is loaded.
        try await renderer.setSilenced(true)
        now = await factors(renderer)
        #expect(now.page == 0 && now.frame == 0 && now.levels.count == 2 && now.levels.allSatisfy { $0 == 0 }, "\(now)")
        #expect(await read(renderer, "[document.getElementById('a').volume, window.frames[0].document.getElementById('b').volume]") as? [Double] == [0.8, 0.5])
        #expect(renderer.status.web?.silenced == true && renderer.status.web?.volume == 0)
        // The sound switch is another thing, and stays what it was.
        #expect(try await renderer.setMuted(false) == .live)
        // The option `volume` changed meanwhile is kept for the end of the silence.
        _ = try await renderer.setOptions(OptionChanges(volume: 0.25).resolved(defaultFPS: 30), changed: ["volume"])
        now = await factors(renderer)
        #expect(now.page == 0 && now.frame == 0, "\(now)")
        // A frame the page makes while it is silenced starts silenced too.
        _ = await renderer.evaluateForTesting("""
        var late = document.createElement('iframe'); late.id = 'late'; late.src = 'late.html'; document.body.appendChild(late); 'ok'
        """)
        #expect(await wait { await read(renderer, "!!(window.frames[1] && window.frames[1].__driftglassPlayback && window.frames[1].document.getElementById('c'))") as? Bool == true })
        #expect(await read(renderer, "window.frames[1].__driftglassPlayback.volume()") as? Double == 0)

        // The silence ends: the option's value, in the page and in both frames.
        try await renderer.setSilenced(false)
        now = await factors(renderer)
        #expect(now.page == 0.25 && now.frame == 0.25, "\(now)")
        #expect(now.levels.contains { abs($0 - 0.2) < 0.001 } && now.levels.contains { abs($0 - 0.125) < 0.001 }, "\(now.levels)")
        #expect(await read(renderer, "window.frames[1].__driftglassPlayback.volume()") as? Double == 0.25)
        #expect(renderer.status.web?.silenced == nil && renderer.status.web?.volume == 0.25)
        // The same page all the while.
        #expect(await read(renderer, "window.marker") as? String == "same page" && renderer.position > loadedAt)
        // Asked twice, told once; and the owner's switch still needs its load.
        try await renderer.setSilenced(false)
        guard case .needsRebuild = try await renderer.setMuted(true) else {
            Issue.record("a page's own sound switch changes only with a load")
            return
        }
    }

    @Test func aPageMadeSilencedIsLoadedWithTheFactorZeroAndTakesTheVolumeWhenItEnds() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(in: scratch, options: OptionChanges(volume: 0.6), silenced: true)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(await wait { await read(renderer, "!!(window.frames[0] && window.frames[0].__driftglassPlayback)") as? Bool == true })
        var now = await factors(renderer)
        #expect(now.page == 0 && now.frame == 0 && now.levels.allSatisfy { $0 == 0 }, "\(now)")
        #expect(renderer.status.web?.silenced == true && renderer.status.web?.volume == 0)
        try await renderer.setSilenced(false)
        now = await factors(renderer)
        #expect(now.page == 0.6 && now.frame == 0.6, "\(now)")
        #expect(now.levels.contains { abs($0 - 0.48) < 0.001 } && now.levels.contains { abs($0 - 0.3) < 0.001 }, "\(now.levels)")
    }

    // MARK: The audio hub

    final class Serving: @unchecked Sendable { var on = true }

    @Test func aListenerThatIsNoLongerServedGetsSilenceOnce() async {
        let page = FakeAudioRenderer(kind: "web")
        page.reads = true
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .testSweep, synthetic: .sweep(dBFS: -6)))
        defer { hub.shutdown() }
        let serving = Serving()
        hub.provider = { [weak page] in
            guard let page else { return [] }
            // As the session does for a wallpaper whose option `audio` is off: it plays on, and
            // is no listener any more.
            return [AudioHub.Consumer(display: 1, asking: serving.on, listener: serving.on ? page : nil)]
        }
        hub.refresh()
        let heard = await wait(timeout: 10) { page.delivered.count > 15 && (page.delivered.last?.contains { $0 > 0.01 } ?? false) }
        #expect(heard, "the page hears the sweep: \(page.delivered.count) blocks")
        serving.on = false
        hub.refresh()
        try? await Task.sleep(nanoseconds: 400_000_000)
        let count = page.delivered.count
        #expect(page.delivered.last?.count == 128 && page.delivered.last?.allSatisfy { $0 == 0 } == true, "the last thing it got is silence")
        #expect(page.delivered.dropLast().last?.contains { $0 > 0.01 } == true, "one block of zeros, right after the sound")
        try? await Task.sleep(nanoseconds: 800_000_000)
        #expect(page.delivered.count == count, "and nothing after it")
        // Served again and dropped again: silence again.
        serving.on = true
        hub.refresh()
        let again = await wait(timeout: 10) { page.delivered.count > count + 10 && (page.delivered.last?.contains { $0 > 0.01 } ?? false) }
        #expect(again)
        serving.on = false
        try? await Task.sleep(nanoseconds: 400_000_000)
        #expect(page.delivered.last?.allSatisfy { $0 == 0 } == true)
    }
}
