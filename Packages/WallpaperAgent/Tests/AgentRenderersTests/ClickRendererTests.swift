import AppKit
import Foundation
import QuartzCore
import SceneHostKit
import Testing
import WebKit
@testable import AgentCore
@testable import AgentRenderers

/// The left mouse button in the renderers (docs/02-architecture.md, "Clicks on the desktop"),
/// without a window and without any event of the system: the tests call `pointerButton` as the
/// display session does.
///
/// The scene part belongs to the one suite of scene renderer tests (one host at a time). The
/// test host draws the pointer square magenta while button 1 is down and leaves an orange square
/// of 96x96 pixels where a click began.
extension SceneRendererTests {
    static let magenta = RGB(255, 0, 255), orange = RGB(255, 128, 0)

    /// A renderer for a 320x200 point display whose host is started with these arguments.
    private func clickRenderer(_ item: TestSceneItem, arguments: [String] = [],
                               options: OptionChanges = OptionChanges()) async throws -> (SceneRenderer, SceneLayers) {
        let base = item.setup()
        let setup = SceneSetup(engine: "test", hostExecutable: TestBinaries.testHost, hostArguments: arguments, assets: base.assets,
                               cacheDirectory: base.cacheDirectory, storageDirectory: base.storageDirectory, itemKey: "item", idleSeconds: 60)
        var configuration = SceneRenderer.Configuration(item: item.item.folder ?? item.scratch.url, plan: ScenePlan(setup: setup),
                                                        target: RenderTarget(pointWidth: 320, pointHeight: 200, scale: 1, frameRate: 60))
        configuration.properties = PropertySet(item: item.item).payload()
        configuration.hostStandardError = URL(fileURLWithPath: "/dev/null")
        configuration.options = options.resolved(defaultFPS: 60)
        let renderer = SceneRenderer(configuration: configuration)
        let layers = try SceneLayers(renderer)
        layers.container.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        layers.container.layoutIfNeeded()
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 80, y: 150)), "nothing is loaded yet")
        _ = try await renderer.prepare()
        renderer.resume()
        return (renderer, layers)
    }

    @Test func aClickReachesAHostThatListsButtonsAndLeavesItsMark() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await clickRenderer(item)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(renderer.takesClicks && renderer.status.scene?.takesClicks == true)
        #expect(renderer.status.scene?.hostTakes?.contains("buttons") == true && renderer.status.scene?.clickEvents == 0)

        // The press: the pointer square is there at once, magenta.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 80, y: 150)))
        #expect(await sceneWait { layers.livePixel(0.25, 0.75) == Self.magenta }, "\(String(describing: layers.livePixel(0.25, 0.75)))")
        // (A sample can land on the moving bar of the pattern, so plain colours are waited for.)
        #expect(await sceneWait(timeout: 3) { layers.livePixel(0.125, 0.55) == .blue }, "no mark before the button comes up")
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 90, y: 150)), "the button is down already")
        #expect(renderer.status.scene?.clickEvents == 0, "a press alone is no click")
        // The button stays down while the pointer moves.
        renderer.pointerMoved(to: CGPoint(x: 240, y: 50))
        #expect(await sceneWait { layers.livePixel(0.75, 0.25) == Self.magenta }, "\(String(describing: layers.livePixel(0.75, 0.25)))")
        // The release: a click. The mark is where the button went down, the square cyan again.
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 240, y: 50)))
        #expect(await sceneWait { layers.livePixel(0.75, 0.25) == .cyan })
        #expect(await sceneWait { layers.livePixel(0.125, 0.55) == Self.orange }, "\(String(describing: layers.livePixel(0.125, 0.55)))")
        #expect(layers.livePixel(0.25, 0.75) == Self.orange, "the middle of the mark, where the pointer no longer is")
        #expect(await sceneWait(timeout: 3) { layers.livePixel(0.6, 0.9) == .white }, "and nothing elsewhere")
        #expect(renderer.status.scene?.clickEvents == 1)
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 240, y: 50)), "a release without a press")
        #expect(!renderer.pointerButton(.cancel, at: CGPoint(x: 240, y: 50)))
        #expect(renderer.status.scene?.clickEvents == 1 && renderer.status.scene?.hostStarts == 1)
        await end(renderer)
    }

    @Test func aHostThatDoesNotListButtonsIsNeverSentOne() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await clickRenderer(item, arguments: ["--takes", "setMuted,fps"])
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(!renderer.takesClicks && renderer.status.scene?.takesClicks == false)
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 80, y: 150)))
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 80, y: 150)))
        // The pointer still arrives, with no button.
        renderer.pointerMoved(to: CGPoint(x: 80, y: 150))
        #expect(await sceneWait { layers.livePixel(0.25, 0.75) == .cyan })
        #expect(renderer.status.scene?.clickEvents == 0 && renderer.status.scene?.pointerEvents == 1)
        await end(renderer)
    }

    /// With bars beside the picture a press over a bar is not on the scene; a release there
    /// still ends the press, at the nearest place of the picture.
    @Test func aClickIsAPlaceInThePictureLikeThePointer() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await clickRenderer(item, arguments: ["--takes", "buttons", "--scene-size", "200x100"],
                                                         options: OptionChanges(scaling: .fit))
        // The picture is 320x160 in the middle of the 320x200 display: bars of 20 above and below.
        #expect(await sceneWait { layers.liveSize?.width == 320 && layers.liveSize?.height == 160 })
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 160, y: 5)), "over the bar above the picture")
        #expect(renderer.status.scene?.clickEvents == 0)
        // The middle of the lower half of the picture: y = 20 + 120 of 160.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 160, y: 140)))
        #expect(await sceneWait { layers.livePixel(0.5, 0.75) == Self.magenta }, "\(String(describing: layers.livePixel(0.5, 0.75)))")
        // Released over the bar below: the button comes up at the lower edge of the picture.
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 160, y: 197)))
        #expect(await sceneWait { layers.livePixel(0.5, 0.75) == Self.orange }, "\(String(describing: layers.livePixel(0.5, 0.75)))")
        #expect(await sceneWait { layers.livePixel(0.5, 0.99) == .cyan }, "\(String(describing: layers.livePixel(0.5, 0.99)))")
        #expect(renderer.status.scene?.clickEvents == 1)
        await end(renderer)
    }

    /// The layer mirrors the picture for a host that does not: a press a quarter in from the
    /// left of the display is three quarters in from the left of the unmirrored frame.
    @Test func aClickFollowsTheMirror() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await clickRenderer(item, arguments: ["--takes", "buttons"], options: OptionChanges(flip: true))
        #expect(await sceneWait { quarters(layers) == [.red, .green, .blue, .white] })
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 80, y: 50)))
        #expect(await sceneWait { layers.livePixel(0.75, 0.25) == Self.magenta }, "\(String(describing: layers.livePixel(0.75, 0.25)))")
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 80, y: 50)))
        #expect(await sceneWait { layers.livePixel(0.75, 0.25) == .cyan && layers.livePixel(0.65, 0.4) == Self.orange },
                "\(String(describing: layers.livePixel(0.65, 0.4)))")
        #expect(await sceneWait(timeout: 3) { layers.livePixel(0.25, 0.25) == .red }, "nothing on the side the display shows the press on")
        await end(renderer)
    }

    /// A press whose wallpaper is held ends: the host is told that the button is up, so that
    /// none stays down in the scene. The agent counts no click. (For the host the end of a
    /// press is a release: the protocol has the state of the buttons and no other word, so the
    /// test host leaves its mark.)
    @Test func aPressEndsWithoutACountedClickWhenTheSceneIsHeld() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await clickRenderer(item)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 80, y: 150)))
        #expect(await sceneWait { layers.livePixel(0.25, 0.75) == Self.magenta })
        renderer.pause(keepPicture: true)
        #expect(await sceneWait { renderer.status.scene?.host == "paused" })
        // The session cancels the press of a wallpaper that stopped playing.
        #expect(renderer.pointerButton(.cancel, at: CGPoint(x: 80, y: 150)))
        #expect(renderer.status.scene?.clickEvents == 0, "no click is counted")
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 80, y: 150)), "a held scene takes no press")
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 80, y: 150)), "and the press that was cancelled has no release")
        renderer.resume()
        #expect(await sceneWait { renderer.status.scene?.host == "running" })
        // The host was told the button is up: the square is no longer magenta.
        renderer.pointerMoved(to: CGPoint(x: 240, y: 150))
        #expect(await sceneWait { layers.livePixel(0.75, 0.75) == .cyan }, "\(String(describing: layers.livePixel(0.75, 0.75)))")
        #expect(await sceneWait { layers.livePixel(0.25, 0.75) == Self.orange }, "\(String(describing: layers.livePixel(0.25, 0.75)))")
        // And the next press is a press again.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 240, y: 50)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 240, y: 50)))
        #expect(await sceneWait { layers.livePixel(0.65, 0.4) == Self.orange })
        #expect(renderer.status.scene?.clickEvents == 1)
        await end(renderer)
    }
}

extension SceneRendererTests {
    /// Review of the finishing round: a click is a press and its release in one and the same
    /// loaded scene. When the scene was loaded again inside its host between the two (a property
    /// only a load can show), the scene that took the press is gone: the release is no click.
    @Test func aReleaseAfterTheSceneWasLoadedAgainIsNotCountedAsAClick() async throws {
        let item = try TestSceneItem()
        let (renderer, layers) = try await clickRenderer(item)
        #expect(await shows(layers, [.red, .green, .blue, .white]))
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 80, y: 150)))
        #expect(await sceneWait { layers.livePixel(0.25, 0.75) == Self.magenta })
        var properties = PropertySet(item: item.item)
        let changed = try properties.apply(["bottomright": .string("0 1 0")], replacing: false).get()
        try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        #expect(renderer.status.scene?.hostStarts == 1, "loaded again inside the same host")
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 80, y: 150)), "the scene that took the press was loaded again")
        #expect(renderer.status.scene?.clickEvents == 0, "and no click is counted")
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 80, y: 150)), "the press is over")
        // The next click, in the scene as it is now, is whole.
        #expect(await sceneWait(timeout: 5) { renderer.pointerButton(.down, at: CGPoint(x: 240, y: 50)) })
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 240, y: 50)))
        #expect(renderer.status.scene?.clickEvents == 1)
        await end(renderer)
    }
}

/// The page `content/test-items/click-probe` in a web view that is never put into a window. It
/// keeps what it saw in `window.driftglassTest`.
@Suite("Clicks on a web page", .serialized, .showsWindows)
@MainActor
struct WebClickTests {
    private func renderer(_ scratch: Scratch, options: OptionChanges = OptionChanges()) throws -> WebRenderer {
        let item = try TestItems.item("click-probe")
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 800, height: 600)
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
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await condition()
    }

    private func count(_ renderer: WebRenderer, _ name: String) async -> Int? {
        await read(renderer, "driftglassTest.\(name)") as? Int
    }

    /// The events the page saw, as "type target x,y buttons".
    private func events(_ renderer: WebRenderer) async -> [String] {
        guard let list = await read(renderer, "driftglassTest.events") as? [[String: Any]] else { return [] }
        return list.map { event in
            let x = (event["x"] as? Double).map { Int($0.rounded()) } ?? -1, y = (event["y"] as? Double).map { Int($0.rounded()) } ?? -1
            return "\(event["type"] as? String ?? "?") \(event["target"] as? String ?? "?") \(x),\(y) \(event["buttons"] as? Int ?? -1)"
        }
    }

    @Test func aClickIsMouseDownMouseUpAndClickAtTheElementUnderThePointer() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(renderer.takesClicks)
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)), "a held page takes no press")
        renderer.resume()
        #expect(renderer.status.web?.clickEvents == 0)

        // On the empty part of the page.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)))
        #expect(await wait { await self.count(renderer, "downs") == 1 })
        #expect(await count(renderer, "ups") == 0 && renderer.status.web?.clickEvents == 0, "a press alone is no click")
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 510, y: 400)), "the button is down already")
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400)))
        #expect(await wait { await self.count(renderer, "clicks") == 1 })
        #expect(await events(renderer) == ["mousedown BODY 500,400 1", "mouseup BODY 500,400 0", "click BODY 500,400 0"])
        #expect(await count(renderer, "panelClicks") == 0)
        #expect(renderer.status.web?.clickEvents == 1)
        // Synthetic, like the pointer's movements: the page can tell, and nothing of the browser acts on them.
        #expect(await read(renderer, "driftglassTest.events.every(function (e) { return e.trusted === false && e.button === 0; })") as? Bool == true)
        // The page shows where: a blue square where the button went down, a green one where the click was.
        #expect(await read(renderer, "Array.from(document.getElementsByClassName('click')).map(function (n) { return n.style.left + ' ' + n.style.top; })")
            as? [String] == ["470px 370px"])
        #expect(await read(renderer, "document.getElementsByClassName('down').length") as? Int == 1)

        // On the panel (x 80..<320, y 60..<180 of 800x600): its own listener hears the click.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 200, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 200, y: 120)))
        #expect(await wait { await self.count(renderer, "panelClicks") == 1 })
        #expect(await events(renderer).suffix(3) == ["mousedown panel 200,120 1", "mouseup panel 200,120 0", "click panel 200,120 0"])
        #expect(await read(renderer, "document.getElementById('panel').className") as? String == "on")
        #expect(renderer.status.web?.clickEvents == 2)
        // Where the agent remembers the element of the press, the page cannot look.
        #expect(await read(renderer, "typeof window.__driftglassPress") as? String == "undefined")
        // Nor is there anything in the page's world to call the agent with.
        #expect(await read(renderer, "!!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(WebCourier.handlerName))") as? Bool == false)
        #expect(await read(renderer, "typeof window.__driftglassCourier") as? String == "undefined")
    }

    @Test func aPressOnOneElementReleasedOnAnotherClicksWhatHoldsBoth() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        // Down on the panel, up on the empty page: the click goes to the body, as in a browser.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 200, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 600, y: 400)))
        #expect(await wait { await self.count(renderer, "clicks") == 1 })
        #expect(await events(renderer) == ["mousedown panel 200,120 1", "mouseup BODY 600,400 0", "click BODY 600,400 0"])
        #expect(await count(renderer, "panelClicks") == 0, "the panel was not clicked")
        // The other way round.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 600, y: 400)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 200, y: 120)))
        #expect(await wait { await self.count(renderer, "clicks") == 2 })
        #expect(await events(renderer).suffix(3) == ["mousedown BODY 600,400 1", "mouseup panel 200,120 0", "click BODY 200,120 0"])
        #expect(await count(renderer, "panelClicks") == 0)
        #expect(renderer.status.web?.clickEvents == 2)
    }

    @Test func aReleaseWithoutAPressIsNothingAndACancelledPressIsNoClick() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400)))
        #expect(!renderer.pointerButton(.cancel, at: CGPoint(x: 500, y: 400)))
        // The page is held while the button is down: the press ends, and nothing was clicked.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 200, y: 120)))
        #expect(await wait { await self.count(renderer, "downs") == 1 })
        renderer.pause(keepPicture: false)
        #expect(renderer.pointerButton(.cancel, at: CGPoint(x: 200, y: 120)))
        #expect(await wait { await self.count(renderer, "ups") == 1 })
        #expect(await events(renderer) == ["mousedown panel 200,120 1", "mouseup panel 200,120 0"])
        #expect(await count(renderer, "clicks") == 0 && renderer.status.web?.clickEvents == 0)
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 200, y: 120)), "a held page takes no press")
        renderer.resume()
        // The next click is whole again, and the cancelled press left nothing behind.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 200, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 200, y: 120)))
        #expect(await wait { await self.count(renderer, "panelClicks") == 1 })
        #expect(renderer.status.web?.clickEvents == 1)
    }

    /// What an element does on a click happens: the dispatched `click` runs its activation, as
    /// `element.click()` would. A press and a release alone do nothing of the browser's own.
    @Test func aClickDoesWhatTheElementDoesOnAClick() async throws {
        let scratch = try Scratch()
        try scratch.write("own/project.json", #"{"type":"web","file":"index.html","title":"Controls"}"#)
        try scratch.write("own/index.html", """
        <!doctype html><html><body style="margin:0">
        <input type="checkbox" id="box" style="position:absolute;left:100px;top:100px;width:40px;height:40px;margin:0">
        <a id="link" href="#there" style="position:absolute;left:300px;top:100px;width:100px;height:40px;display:block">there</a>
        <button id="button" style="position:absolute;left:500px;top:100px;width:100px;height:40px" onclick="window.pressed = (window.pressed || 0) + 1">b</button>
        </body></html>
        """)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("own").path).get()
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 800, height: 600)
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()

        // A press alone changes nothing.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 120, y: 120)))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(await read(renderer, "document.getElementById('box').checked") as? Bool == false)
        // Its release makes the click: the checkbox is ticked.
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 120, y: 120)))
        #expect(await wait(timeout: 5) { await self.read(renderer, "document.getElementById('box').checked") as? Bool == true })
        // A link inside the page is followed.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 350, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 350, y: 120)))
        #expect(await wait(timeout: 5) { await self.read(renderer, "location.hash") as? String == "#there" })
        // A button's own handler runs.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 550, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 550, y: 120)))
        #expect(await wait(timeout: 5) { await self.read(renderer, "window.pressed") as? Int == 1 })
        // A press that is cancelled ticks nothing.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 120, y: 120)))
        #expect(renderer.pointerButton(.cancel, at: CGPoint(x: 120, y: 120)))
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(await read(renderer, "document.getElementById('box').checked") as? Bool == true, "still ticked, not toggled again")
        #expect(renderer.failure == nil && renderer.status.web?.clickEvents == 3)
    }

    /// A mirrored page has the click on its other side, like the pointer.
    @Test func aClickFollowsTheMirror() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch, options: OptionChanges(flip: true))
        defer { renderer.teardown() }
        guard case .view(let container) = renderer.presentation else {
            Issue.record("a web renderer presents a view")
            return
        }
        _ = try await renderer.prepare()
        renderer.resume()
        let width = Int(container.bounds.width)
        // 100 points from the left of the display is 100 from the right of the page.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 100, y: 500)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 100, y: 500)))
        #expect(await wait { await self.count(renderer, "clicks") == 1 })
        #expect(await events(renderer) == ["mousedown BODY \(width - 100),500 1", "mouseup BODY \(width - 100),500 0", "click BODY \(width - 100),500 0"])
        // The panel is on the right-hand side of the mirrored display.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: Double(width) - 200, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: Double(width) - 200, y: 120)))
        #expect(await wait { await self.count(renderer, "panelClicks") == 1 })
    }

    // MARK: Review of the finishing round

    /// A page of its own in the scratch folder, in a web view of 800x600 points.
    private func ownPage(_ scratch: Scratch, _ html: String) throws -> WebRenderer {
        try scratch.write("own/project.json", #"{"type":"web","file":"index.html","title":"Probe"}"#)
        try scratch.write("own/index.html", html)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("own").path).get()
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 800, height: 600)
        return WebRenderer(configuration: configuration)
    }

    /// The reviewer's scenario: a press, the page's web content process is killed, the release.
    /// Nothing is there to click: the release is not forwarded, no click is counted, and the
    /// renderer takes neither a press nor the pointer until it is made again.
    @Test func aPageWhoseProcessEndedTakesNoPressAndIsCreditedWithNoClick() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        let own = try #require(renderer.contentProcessForTesting, "the page's web content process was not found")
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)))
        #expect(await wait { await self.count(renderer, "downs") == 1 })
        #expect(WebKitProcesses.kill(own))
        #expect(await wait { renderer.failure != nil }, "WebKit says when the process of a page ends")
        #expect(renderer.status.health == "failed" && !renderer.isAdvancing)
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400)), "the page that took the press is gone")
        #expect(!renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)), "a page without a process takes no press")
        #expect(!renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400)))
        let moves = renderer.status.web?.pointerEvents
        renderer.pointerMoved(to: CGPoint(x: 10, y: 10))
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(renderer.status.web?.pointerEvents == moves, "nor the pointer")
        #expect(renderer.status.web?.clickEvents == 0, "no click is counted for a page that is gone")
    }

    /// The same when the release comes before WebKit has said that the process ended: it is
    /// sent, the page never answers, and no click is counted.
    @Test func aReleaseThatNeverReachedThePageIsNoClick() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        let own = try #require(renderer.contentProcessForTesting, "the page's web content process was not found")
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)))
        #expect(await wait { await self.count(renderer, "downs") == 1 })
        #expect(WebKitProcesses.kill(own))
        let told = renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400))
        #expect(await wait { renderer.failure != nil })
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(renderer.status.web?.clickEvents == 0, "the release was \(told ? "sent" : "not sent"); the page never got it")
    }

    /// A page whose `mousedown` listener removes the element that was pressed gets `mouseup`
    /// and no `click`, as in a browser. The count is of clicks the page really got.
    @Test func aReleaseAfterThePageRemovedThePressedElementIsNotCountedAsAClick() async throws {
        let scratch = try Scratch()
        let renderer = try ownPage(scratch, """
        <!doctype html><html><body style="margin:0;width:800px;height:600px">
        <div id="box" style="position:absolute;left:100px;top:100px;width:200px;height:200px;background:red"></div>
        <script>
        var seen = [];
        function name(event) { return event.type + ' ' + (event.target.id || event.target.tagName); }
        document.getElementById('box').addEventListener('mousedown', function (event) { seen.push(name(event)); this.remove(); });
        document.addEventListener('mouseup', function (event) { seen.push(name(event)); });
        document.addEventListener('click', function (event) { seen.push(name(event)); });
        </script></body></html>
        """)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 200, y: 200)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 200, y: 200)), "the release is sent: the page gets its mouseup")
        #expect(await wait { (await self.read(renderer, "seen") as? [String])?.count == 2 })
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(await read(renderer, "seen") as? [String] == ["mousedown box", "mouseup BODY"])
        #expect(renderer.status.web?.clickEvents == 0, "the page got no click event, so none is counted")
        // A click on what is still there is whole, and counted.
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400)))
        #expect(await wait { renderer.status.web?.clickEvents == 1 })
        #expect(await read(renderer, "seen") as? [String] == ["mousedown box", "mouseup BODY", "mouseup BODY", "click BODY"])
    }

    /// 0.2 s of digital silence with a sound track (8 kHz, 8 bit, one channel), as a data URL:
    /// WebKit asks for a user action before it plays it in a muted wallpaper, and nothing is
    /// heard if it does play.
    private static var silentClip: String {
        let samples = 1600
        var bytes = [UInt8]()
        func little(_ value: Int, _ count: Int) { for index in 0..<count { bytes.append(UInt8((value >> (8 * index)) & 0xff)) } }
        bytes += Array("RIFF".utf8); little(36 + samples, 4); bytes += Array("WAVEfmt ".utf8)
        little(16, 4); little(1, 2); little(1, 2); little(8000, 4); little(8000, 4); little(1, 2); little(8, 2)
        bytes += Array("data".utf8); little(samples, 4)
        bytes += [UInt8](repeating: 128, count: samples)
        return "data:audio/wav;base64," + Data(bytes).base64EncodedString()
    }

    /// WebKit runs a script the application evaluates as a user gesture, and with it every
    /// function of the page that runs inside: a listener of a dispatched event, the page's
    /// property listener, a getter the page put where a question of the agent passes. Such a
    /// function may then do what is reserved for a real click (start sound in a muted
    /// wallpaper, for one). So the agent evaluates nothing in the page (`WebCourier`): here a
    /// page records, in everything the agent can make it run, whether it is activated and
    /// whether it may start sound, and never is.
    @Test func nothingTheAgentSendsToThePageIsAUserGesture() async throws {
        let scratch = try Scratch()
        let renderer = try ownPage(scratch, """
        <!doctype html><html><body style="margin:0;width:800px;height:600px"><script>
        var seen = [], tried = {};
        function note(what) {
          var activation = navigator.userActivation;
          seen.push(what + (activation && activation.isActive ? ' ACTIVE' : ' inactive') + (activation && activation.hasBeenActive ? ' has-been' : ''));
          if (tried[what]) { return; }
          tried[what] = true;
          var clip = new Audio('\(Self.silentClip)');
          clip.play().then(function () { seen.push(what + ' sound-allowed'); clip.pause(); }, function () { seen.push(what + ' sound-refused'); });
        }
        ['mousemove', 'mousedown', 'mouseup', 'click'].forEach(function (type) {
          document.addEventListener(type, function () { note(type); });
        });
        window.wallpaperPropertyListener = {
          applyUserProperties: function () { note('user-properties'); },
          applyGeneralProperties: function () { note('general-properties'); },
          setPaused: function () { note('set-paused'); }
        };
        // A page that puts its own code where the agent's questions pass.
        Object.defineProperty(document, 'visibilityState', { configurable: true, get: function () { note('getter'); return 'visible'; } });
        var map = Array.prototype.map;
        Array.prototype.map = function () { note('array-method'); return map.apply(this, arguments); };
        </script></body></html>
        """)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        // Everything the agent does with a running page, with nothing read in between (a read
        // by the test is itself an evaluated script).
        try await Task.sleep(nanoseconds: 700_000_000)
        renderer.pointerMoved(to: CGPoint(x: 100, y: 100))
        renderer.pointerMoved(to: CGPoint(x: 300, y: 200))
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 300, y: 200)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 300, y: 200)))
        await renderer.refreshStatus(limit: 6)
        _ = try await renderer.setOptions(OptionChanges(volume: 0.5).resolved(defaultFPS: 30), changed: ["volume"])
        renderer.pause(keepPicture: false)
        try await Task.sleep(nanoseconds: 400_000_000)
        renderer.resume()
        await renderer.checkHealth()
        await renderer.refreshStatus(limit: 6)
        #expect(await wait { renderer.status.web?.clickEvents == 1 })
        #expect(renderer.status.health == "ok" && renderer.status.web?.api.propertiesDelivered == true)

        let seen = try #require(await read(renderer, "seen") as? [String])
        for what in ["general-properties", "user-properties", "set-paused", "mousemove", "mousedown", "mouseup", "click", "getter", "array-method"] {
            #expect(seen.contains("\(what) inactive"), "the page's \(what) code ran: \(seen)")
            #expect(seen.contains("\(what) sound-refused"), "and could not start sound: \(seen)")
        }
        #expect(!seen.contains { $0.contains("ACTIVE") || $0.contains("has-been") || $0.contains("sound-allowed") }, "\(seen)")
        // What this test would have seen of a gesture: a script evaluated in the page is one.
        let evaluated = await read(renderer, "(function () { document.dispatchEvent(new MouseEvent('mousemove')); return seen[seen.length - 1]; })()") as? String
        #expect(evaluated == "mousemove ACTIVE has-been", "\(evaluated ?? "nil")")
    }

    /// The page loads itself again: the new document asks for work like the first one, and
    /// what the old one was asked and never answered does not hold anything up.
    @Test func aPageThatLoadsItselfAgainIsStillReached() async throws {
        let scratch = try Scratch()
        let renderer = try renderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 500, y: 400)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 500, y: 400)))
        #expect(await wait { renderer.status.web?.clickEvents == 1 })
        #expect(await renderer.evaluateForTesting("window.before = 1; location.reload(); 'asked'") == "asked")
        let again = await wait {
            let marker = await self.read(renderer, "typeof window.before") as? String
            let downs = await self.count(renderer, "downs")
            return marker == "undefined" && downs == 0
        }
        #expect(again, "the page was loaded again")
        await renderer.checkHealth()
        #expect(renderer.status.health == "ok" && renderer.failure == nil)
        #expect(renderer.pointerButton(.down, at: CGPoint(x: 200, y: 120)))
        #expect(renderer.pointerButton(.up, at: CGPoint(x: 200, y: 120)))
        #expect(await wait { await self.count(renderer, "panelClicks") == 1 })
        #expect(await wait { renderer.status.web?.clickEvents == 2 })
        await renderer.refreshStatus(limit: 6)
        #expect(renderer.status.web?.visibility != nil)
    }
}
