import Foundation
import SceneHostKit
import Testing

/// The optional part `buttons` (increment 4, finishing round): a mouse button in `pointer`
/// reaches the engine only in a host that lists `buttons` in `hello.takes`. The test host shows
/// what it was told: the pointer square is magenta while button 1 is down, and a click (down,
/// then up) leaves an orange square of 96x96 pixels where the button went down.
@Suite(.serialized) struct ButtonTests {
    static let magenta = PixelRGBA(255, 0, 255), cyan = PixelRGBA(0, 255, 255), orange = PixelRGBA(255, 128, 0)

    /// Waits until the newest frame has these colours at the extra sample points.
    private func shows(_ recorder: Recorder, _ expected: [PixelRGBA]) async -> Bool {
        recorder.clearFrames()
        return await TestSupport.waitUntil(timeout: 5) { recorder.frames.last?.extra == expected }
    }

    @Test func buttonsIsOneOfTheOptionalParts() {
        #expect(HostTake.buttons == "buttons")
        // Increment 6 added `audio` and Wallpaper Engine's per-wallpaper options after these.
        #expect(Array(HostTake.all.prefix(8)) == ["setMuted", "setVolume", "setRate", "scaling", "flip", "scale", "fps", "buttons"])
        #expect(HostTake.all == ["setMuted", "setVolume", "setRate", "scaling", "flip", "scale", "fps", "buttons", "audio",
                                 "color", "brightness", "contrast", "saturation", "hue", "filter", "filterStrength", "parallax"])
    }

    @Test func aClickLeavesAMarkWhereTheButtonWentDown() async throws {
        try await withLoadedHost { client, recorder, _, item in
            // 256x160. The pointer at (0.25, 0.75) is pixel (63, 119); (30, 90) is inside the mark
            // a click there leaves and outside the pointer square; (191, 39) is the pointer at
            // (0.75, 0.25).
            recorder.sampleAlso([(63, 119), (30, 90), (191, 39)])
            #expect(await shows(recorder, [blue, blue, green]), "\(String(describing: recorder.frames.last?.extra))")
            try await client.pointerAndWait(x: 0.25, y: 0.75, buttons: 1)
            #expect(await shows(recorder, [Self.magenta, blue, green]), "the button is down, no mark yet: \(String(describing: recorder.frames.last?.extra))")
            // The button stays down while the pointer goes elsewhere.
            try await client.pointerAndWait(x: 0.75, y: 0.25, buttons: 1)
            #expect(await shows(recorder, [blue, blue, Self.magenta]), "\(String(describing: recorder.frames.last?.extra))")
            // It comes up: a click. The mark is where it went down.
            try await client.pointerAndWait(x: 0.75, y: 0.25, buttons: 0)
            #expect(await shows(recorder, [Self.orange, Self.orange, Self.cyan]), "\(String(describing: recorder.frames.last?.extra))")
            // A second click elsewhere keeps the first mark; the pointer square is drawn above a mark.
            try await client.pointerAndWait(x: 0.75, y: 0.25, buttons: 1)
            try await client.pointerAndWait(x: 0.75, y: 0.25, buttons: 0)
            recorder.sampleAlso([(63, 119), (30, 90), (191, 39), (160, 20)])
            #expect(await shows(recorder, [Self.orange, Self.orange, Self.cyan, Self.orange]), "\(String(describing: recorder.frames.last?.extra))")
            // The right button alone is no click of button 1.
            try await client.pointerAndWait(x: 0.25, y: 0.25, buttons: 2)
            try await client.pointerAndWait(x: 0.25, y: 0.25, buttons: 0)
            recorder.sampleAlso([(63, 39), (40, 20)])
            #expect(await shows(recorder, [Self.cyan, red]), "\(String(describing: recorder.frames.last?.extra))")
            // A load starts afresh: no pointer, no marks.
            _ = try await client.load(LoadParameters(item: item.path, assets: nil, width: 256, height: 160, fps: 60))
            recorder.sampleAlso([(63, 119), (30, 90), (191, 39)])
            #expect(await shows(recorder, [blue, blue, green]), "\(String(describing: recorder.frames.last?.extra))")
        }
    }

    /// A host that does not list `buttons` is handed none by the runtime, whatever a client sends.
    @Test func aHostThatDoesNotListButtonsNeverSeesOne() async throws {
        try await withLoadedHost(extra: ["--takes", "setMuted,fps"]) { client, recorder, _, _ in
            recorder.sampleAlso([(63, 119), (30, 90)])
            try await client.pointerAndWait(x: 0.25, y: 0.75, buttons: 1)
            #expect(await shows(recorder, [Self.cyan, blue]), "the square stays cyan: \(String(describing: recorder.frames.last?.extra))")
            try await client.pointerAndWait(x: 0.25, y: 0.75, buttons: 0)
            try await Task.sleep(nanoseconds: 200_000_000)
            #expect(await shows(recorder, [Self.cyan, blue]), "and no click was seen: \(String(describing: recorder.frames.last?.extra))")
        }
        // Listed alone, it is taken.
        let client = SceneHostClient(configuration: TestSupport.configuration(extra: ["--takes", "buttons"]), deliveryQueue: DispatchQueue(label: "test"))
        let hello = try await client.start()
        #expect(hello.takes == ["buttons"] && hello.doesTake(HostTake.buttons) && !hello.doesTake(HostTake.fps))
        await client.terminate()
    }
}
