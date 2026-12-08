import Foundation
import SceneHostKit
import Testing

/// The mouse button of `pointer` in the real engine (increment 4, finishing round). The host
/// lists `buttons` in `hello.takes` and hands a press and its release to the engine
/// (`owe_scene_wallpaper_mouse_button`), which calls the scripts of the layer under the pointer:
/// `cursorDown`, `cursorUp` and `cursorClick`.
///
/// The scene is `dg-synthetic` with another script on the alpha of its tile (x 120..<520,
/// y 420..<660 of 1280x720): 0.25 until the script heard anything, 0.75 after a `cursorDown`,
/// 1 after a `cursorClick`. The tile is orange (1, 0.5, 0) over the backdrop, so its alpha shows
/// in the picture.
@Suite(.serialized) struct ClickTests {
    static let tilePoint = (320, 540)
    static let script = """
    'use strict';
    let downs = 0, ups = 0, clicks = 0;
    export function cursorDown(event) { downs += 1; }
    export function cursorUp(event) { ups += 1; }
    export function cursorClick(event) { clicks += 1; }
    export function update(value) {
    \treturn clicks > 0 ? 1.0 : (downs > 0 ? 0.75 : 0.25);
    }
    """

    /// The alpha the tile is drawn with in the newest frames, to two decimals: read from its red
    /// channel, which is `alpha + u * (1 - alpha)` with u = 320.5 / 1280.
    private func alpha(_ session: WMSession) async throws -> Double {
        let sample = try #require(try await session.frames(6).last)
        let red = Double(sample.pixels[0].red) / 255, u = 320.5 / 1280
        return ((red - u) / (1 - u) * 100).rounded() / 100
    }

    @Test func aClickOnALayerReachesItsScript() async throws {
        try await withWMHost(points: [Self.tilePoint]) { session in
            let item = try WMSupport.scripted(Self.script, in: session.scratch, as: "wm-click")
            var parameters = session.parameters("dg-synthetic")
            parameters.item = item.path
            let loaded = try await session.client.load(parameters)
            #expect(loaded.ok && loaded.issues.isEmpty, "\(loaded.issues)")
            // The pointer over the tile, no button.
            try await session.client.pointerAndWait(x: 0.25, y: 0.75)
            #expect(abs(try await alpha(session) - 0.25) < 0.03, "before any button")
            // The button goes down on the tile.
            try await session.client.pointerAndWait(x: 0.25, y: 0.75, buttons: 1)
            let recorder = session.recorder
            #expect(await WMSupport.waitUntil(timeout: 5) { (recorder.samples.last.map { Double($0.pixels[0].red) } ?? 0) > 200 },
                    "cursorDown was heard: \(String(describing: recorder.samples.last?.pixels))")
            #expect(abs(try await alpha(session) - 0.75) < 0.03, "after the press")
            // It comes up on the tile: a click.
            try await session.client.pointerAndWait(x: 0.25, y: 0.75, buttons: 0)
            #expect(await WMSupport.waitUntil(timeout: 5) { (recorder.samples.last.map { Double($0.pixels[0].red) } ?? 0) > 250 },
                    "cursorClick was heard: \(String(describing: recorder.samples.last?.pixels))")
            #expect(abs(try await alpha(session) - 1) < 0.03, "after the click")
            #expect(recorder.exit == nil && !session.hostLog.contains("script error"), "\(session.hostLog.suffix(600))")
        }
    }

    /// A press beside the layer is not for its script, and a press that is released elsewhere is
    /// a `cursorDown` without a `cursorClick`.
    @Test func aClickBesideALayerIsNotForItsScript() async throws {
        try await withWMHost(points: [Self.tilePoint]) { session in
            let item = try WMSupport.scripted(Self.script, in: session.scratch, as: "wm-click-beside")
            var parameters = session.parameters("dg-synthetic")
            parameters.item = item.path
            _ = try await session.client.load(parameters)
            // On the backdrop, far from the tile.
            try await session.client.pointerAndWait(x: 0.8, y: 0.2, buttons: 1)
            try await session.client.pointerAndWait(x: 0.8, y: 0.2, buttons: 0)
            try await Task.sleep(nanoseconds: 400_000_000)
            #expect(abs(try await alpha(session) - 0.25) < 0.03, "nothing was heard")
            // Down on the tile, up on the backdrop.
            try await session.client.pointerAndWait(x: 0.25, y: 0.75, buttons: 1)
            try await Task.sleep(nanoseconds: 200_000_000)
            try await session.client.pointerAndWait(x: 0.8, y: 0.2, buttons: 1)
            try await session.client.pointerAndWait(x: 0.8, y: 0.2, buttons: 0)
            try await Task.sleep(nanoseconds: 400_000_000)
            #expect(abs(try await alpha(session) - 0.75) < 0.03, "a press, and no click")
        }
    }
}
