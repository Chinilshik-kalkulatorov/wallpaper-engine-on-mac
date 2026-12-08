import AppKit
import Foundation
import Testing
import WebKit
@testable import AgentCore
@testable import AgentRenderers
@testable import AudioCore

/// Audio listeners of a web page (docs/02-architecture.md, "Agent: audio response", "Web
/// pages"), off screen: a real `WKWebView` with a page written here, the agent's own hub with a
/// synthetic tone, and the values the page's listener really got. No sound of the Mac is
/// captured, nothing is played (the page is muted), no helper is started.
@Suite("Web pages: audio listeners", .serialized, .showsWindows)
@MainActor
struct AudioWebTests {
    /// A silent WAV the page tries to play from inside its listener.
    static var silentClip: String {
        let samples = 1600
        var bytes = [UInt8]()
        func little(_ value: Int, _ count: Int) { for index in 0..<count { bytes.append(UInt8((value >> (8 * index)) & 0xff)) } }
        bytes += Array("RIFF".utf8); little(36 + samples, 4); bytes += Array("WAVEfmt ".utf8)
        little(16, 4); little(1, 2); little(1, 2); little(8000, 4); little(8000, 4); little(1, 2); little(8, 2)
        bytes += Array("data".utf8); little(samples, 4)
        bytes += [UInt8](repeating: 128, count: samples)
        return "data:audio/wav;base64," + Data(bytes).base64EncodedString()
    }

    /// The page: one listener that records what it got, how often, whether it was activated,
    /// and whether it may start sound (it must not: the page is muted and gets no gesture).
    static var page: String {
        """
        <!doctype html><html><body style="margin:0;background:#000"><script>
        var got = { calls: 0, times: [], lengths: {}, plain: true, zeros: 0, signal: 0, last: null, active: false, sound: null, tried: false };
        window.wallpaperRegisterAudioListener(function (values) {
          got.calls += 1;
          got.times.push(performance.now());
          got.lengths[values.length] = (got.lengths[values.length] || 0) + 1;
          if (!Array.isArray(values)) { got.plain = false; }
          var any = false;
          for (var i = 0; i < values.length; i += 1) { if (values[i] !== 0) { any = true; break; } }
          if (any) { got.signal += 1; got.last = values.slice(); } else { got.zeros += 1; }
          var activation = navigator.userActivation;
          if (activation && (activation.isActive || activation.hasBeenActive)) { got.active = true; }
          if (!got.tried) {
            got.tried = true;
            var clip = new Audio('\(silentClip)');
            clip.play().then(function () { got.sound = 'allowed'; clip.pause(); }, function () { got.sound = 'refused'; });
          }
        });
        </script></body></html>
        """
    }

    func renderer(_ scratch: Scratch) throws -> WebRenderer {
        try scratch.write("audio/project.json", #"{"type":"web","file":"index.html","title":"Audio listener"}"#)
        try scratch.write("audio/index.html", Self.page)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("audio").path).get()
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 400, height: 300)
        return WebRenderer(configuration: configuration)
    }

    func read(_ renderer: WebRenderer, _ expression: String) async -> Any? {
        guard let text = await renderer.evaluateForTesting("JSON.stringify(\(expression))"),
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return nil }
        return value is NSNull ? nil : value
    }

    func wait(timeout: TimeInterval = 15, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await condition()
    }

    func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Resets what the page counted (an evaluated script, for the test only).
    func resetCounts(_ renderer: WebRenderer) async {
        _ = await renderer.evaluateForTesting("got.calls = 0; got.times = []; got.zeros = 0; got.signal = 0; got.lengths = {}; 'reset'")
    }

    @Test func aListeningPageGetsTheToneInItsBandThirtyTimesASecondAndNoGesture() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .testTone, synthetic: .tone(frequencies: [760], dBFS: -6)))
        defer { hub.shutdown() }
        hub.provider = { [weak renderer] in
            guard let renderer else { return [] }
            let playing = renderer.readsAudio && renderer.isAdvancing
            return [AudioHub.Consumer(display: 1, asking: playing, listener: playing ? renderer : nil)]
        }
        renderer.setAudioChangeHandler { hub.refresh() }
        #expect(!renderer.readsAudio)
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(await wait { renderer.readsAudio }, "the courier hears that the page registered a listener")
        hub.refresh()
        #expect(hub.status().source == "test-tone" && hub.status().demand == [1])

        // Two seconds of the tone or more (a busy machine), nothing read in between (a read is an
        // evaluated script): the agent's own count is watched instead.
        await pause(2.2)
        _ = await wait(timeout: 10) { hub.deliveries >= 60 }
        let status = hub.status()
        #expect(status.capturing && status.level > 0.7 && status.sampleRate == 48_000 && status.channels == 2, "\(status)")
        let got = try #require(await read(renderer, "got") as? [String: Any])
        let calls = got["calls"] as? Int ?? 0
        #expect(calls >= 20 && calls <= hub.deliveries, "\(calls) calls, \(hub.deliveries) handed over")
        #expect((got["lengths"] as? [String: Int]) == ["128": calls], "every call had 128 values: \(got["lengths"] ?? "nil")")
        #expect(got["plain"] as? Bool == true, "a plain array")
        let last = try #require(got["last"] as? [Double])
        let band = try #require(SpectrumAnalyzer().band(of: 760))
        let left = Array(last[0..<64]), right = Array(last[64..<128])
        #expect(left.indices.max { left[$0] < left[$1] } == band, "left peaks in the band of 760 Hz")
        #expect(right.indices.max { right[$0] < right[$1] } == band, "right too")
        #expect(left[band] > 0.7 && last.allSatisfy { $0 >= 0 && $0 <= 1 }, "clamped to 0…1: \(left[band])")
        // At most 30 a second.
        let times = try #require(got["times"] as? [Double])
        if let first = times.first, let end = times.last, times.count > 10 {
            let rate = Double(times.count - 1) / ((end - first) / 1000)
            #expect(rate <= 30.5 && rate > 5, "\(rate) calls a second (fewer only when the machine is busy: a page slower than 30 a second gets the newest)")
            for start in stride(from: first, to: end - 1000, by: 100) {
                #expect(times.filter { $0 >= start && $0 < start + 1000 }.count <= 31)
            }
        }
        // No gesture: not activated, and the muted page may not start sound. Taken from the
        // first read only: a read is a script the test evaluates, which WebKit takes for a
        // gesture, so calls after it may see the page activated by the test itself.
        #expect(got["active"] as? Bool == false, "a listener call was activated")
        #expect(got["sound"] as? String == "refused", "\(got["sound"] ?? "nil")")

        await renderer.refreshStatus(limit: 3)
        #expect(renderer.status.web?.api.audioListeners == 1 && (renderer.status.web?.api.audioDeliveries ?? 0) >= calls)
        #expect(renderer.status.web?.api.requestedUnsupported.contains("wallpaperRegisterAudioListener") == false)
    }

    @Test func withTheRuleOffTheListenerGetsZerosOnceASecondAndAPausedPageNothing() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        let hub = AudioHub(configuration: AudioHub.Configuration(source: .testTone, synthetic: .tone(frequencies: [3000], dBFS: -6)))
        defer { hub.shutdown() }
        hub.provider = { [weak renderer] in
            guard let renderer else { return [] }
            let playing = renderer.readsAudio && renderer.isAdvancing
            return [AudioHub.Consumer(display: 1, asking: playing, listener: playing ? renderer : nil)]
        }
        renderer.setAudioChangeHandler { hub.refresh() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(await wait { renderer.readsAudio })
        hub.refresh()
        #expect(await wait { hub.status().capturing })

        // The rule off: no capture at once; after the 1.5 s of zeros, zeros once a second.
        hub.setRule(.off)
        #expect(!hub.status().capturing && !hub.status().wanted && hub.status().rule == "off")
        await pause(2)
        await resetCounts(renderer)
        await pause(3.3)
        let got = try #require(await read(renderer, "got") as? [String: Any])
        let calls = got["calls"] as? Int ?? -1
        #expect(calls >= 3 && calls <= 4, "\(calls) calls in 3.3 s")
        #expect(got["signal"] as? Int == 0 && got["zeros"] as? Int == calls, "only zeros")
        #expect((got["lengths"] as? [String: Int]) == ["128": calls])

        // On again: sound again.
        hub.setRule(.on)
        #expect(await wait(timeout: 5) { ((await read(renderer, "got.signal")) as? Int ?? 0) > 0 })

        // A paused page gets nothing, not even zeros.
        renderer.pause(keepPicture: false)
        hub.refresh()
        #expect(hub.status().demand.isEmpty)
        await pause(0.3)
        await resetCounts(renderer)
        await pause(2.5)
        #expect(await read(renderer, "got.calls") as? Int == 0, "nothing reached the paused page")
        // The grace of 3 s, then capture stops.
        #expect(await wait(timeout: 5) { !hub.status().capturing && !hub.status().wanted })
    }
}
