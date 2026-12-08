import Foundation
import Testing
@testable import AgentCore

@Suite("Renderer policy: picture, target, held budget, rebuilds")
struct RendererPolicyTests {
    // MARK: keepPicture

    @Test func aPictureIsKeptOnlyWhileTheOwnersPauseCanBeSeen() {
        #expect(!PausePolicy().keepsPicture)  // playing: nothing to keep
        #expect(PausePolicy(reasons: [.user]).keepsPicture)
        // The power rules hold a wallpaper the owner still sees (increment 4).
        #expect(PausePolicy(reasons: [.battery]).keepsPicture && PausePolicy(reasons: [.user, .battery, .lowPower]).keepsPicture)
        // Every other hold hides the window from the owner, alone or together with his pause.
        for reason in PauseReason.allCases where !PausePolicy.visibleHolds.contains(reason) {
            #expect(!PausePolicy(reasons: [reason]).keepsPicture, "\(reason)")
            #expect(!PausePolicy(reasons: [.user, reason]).keepsPicture, "user + \(reason)")
            #expect(!PausePolicy(reasons: [.battery, reason]).keepsPicture, "battery + \(reason)")
        }
    }

    @Test func theNeedForAPictureChangesWithoutAPlaybackCommand() {
        // The case the session has to catch itself: paused by the owner while the desktop is
        // covered, then the desktop shows again. No play or pause command comes out of the policy.
        var policy = PausePolicy()
        #expect(policy.handle(.occlusionChanged(occluded: true)) == .pause)
        #expect(!policy.keepsPicture)
        #expect(policy.handle(.userPause) == nil)
        #expect(!policy.keepsPicture)
        #expect(policy.handle(.occlusionChanged(occluded: false)) == nil)
        #expect(policy.keepsPicture)
        #expect(policy.handle(.screenLocked) == nil)
        #expect(!policy.keepsPicture)
    }

    // MARK: Render target

    @Test func theTargetOfThisMacIsCappedAtThePanel() {
        // 1470x956 points at backing scale 2 on a 2560x1664 panel.
        let target = RenderTarget.display(pointWidth: 1470, pointHeight: 956, backingScale: 2,
                                          panelPixelWidth: 2560, panelPixelHeight: 1664, frameRate: 30)
        #expect(target.pointSize == CGSize(width: 1470, height: 956))
        #expect(abs(target.scale - 1664.0 / 956.0) < 1e-9)
        #expect(target.pixelWidth <= 2560 && target.pixelHeight <= 1664)
        #expect(target.pixelHeight == 1664)
        #expect(target.pixelWidth >= 2558)
        #expect(target.frameRate == 30)
    }

    @Test func aTargetChangesWithTheDisplayMode() {
        let scaled = RenderTarget.display(pointWidth: 1470, pointHeight: 956, backingScale: 2,
                                          panelPixelWidth: 2560, panelPixelHeight: 1664, frameRate: 30)
        let larger = RenderTarget.display(pointWidth: 1710, pointHeight: 1112, backingScale: 2,
                                          panelPixelWidth: 2560, panelPixelHeight: 1664, frameRate: 30)
        let native = RenderTarget.display(pointWidth: 1280, pointHeight: 832, backingScale: 2,
                                          panelPixelWidth: 2560, panelPixelHeight: 1664, frameRate: 30)
        #expect(scaled != larger)
        #expect(native.scale == 2)
        #expect(native.pixelWidth == 2560 && native.pixelHeight == 1664)
        // Unknown panel: the backing scale.
        let unknown = RenderTarget.display(pointWidth: 1470, pointHeight: 956, backingScale: 2,
                                           panelPixelWidth: nil, panelPixelHeight: nil, frameRate: 30)
        #expect(unknown.scale == 2)
        #expect(unknown.pixelWidth == 2940)
    }

    // MARK: Held budget

    @Test func aHeldRendererThatKeepsWorkingIsOverBudget() {
        // The reviewer's page: a worker kept 48 % of a core busy while held.
        #expect(HeldBudget.exceeded(HeldUsage(seconds: 10, cpuSeconds: 4.8, keepsPicture: false)))
        // A held page as measured: 0.0 to 0.2 % of a core.
        #expect(!HeldBudget.exceeded(HeldUsage(seconds: 10, cpuSeconds: 0.02, keepsPicture: false)))
        #expect(!HeldBudget.exceeded(HeldUsage(seconds: 600, cpuSeconds: 6, keepsPicture: false)))
        #expect(HeldBudget.exceeded(HeldUsage(seconds: 600, cpuSeconds: 31, keepsPicture: false)))
    }

    @Test func theBudgetWaitsForItsGraceAndSparesAVisiblePicture() {
        // Too early to judge: the pause itself (setPaused, a snapshot) costs a little.
        #expect(!HeldBudget.exceeded(HeldUsage(seconds: 3, cpuSeconds: 3, keepsPicture: false)))
        #expect(HeldBudget.exceeded(HeldUsage(seconds: 3, cpuSeconds: 3, keepsPicture: false), grace: 2))
        // The owner sees the picture: never unloaded.
        #expect(!HeldBudget.exceeded(HeldUsage(seconds: 60, cpuSeconds: 60, keepsPicture: true)))
        // No figure, no verdict.
        #expect(!HeldBudget.exceeded(HeldUsage(seconds: 60, cpuSeconds: nil, keepsPicture: false)))
    }

    // MARK: Rebuild limit

    @Test func aFailingRendererIsRebuiltTwiceInTenMinutesAndThenNotAgain() {
        var limit = RebuildLimit()
        let start = Date(timeIntervalSince1970: 1_000_000)
        func admit(after seconds: TimeInterval) -> Bool { limit.admit(at: start.addingTimeInterval(seconds)) }
        #expect(admit(after: 0))
        #expect(admit(after: 60))
        #expect(!admit(after: 120))
        #expect(!admit(after: 599))
        // The first rebuild has left the window.
        #expect(admit(after: 601))
        #expect(!admit(after: 602))
        // A wallpaper the owner sets starts with a fresh allowance.
        limit.reset()
        #expect(admit(after: 603))
    }

    // MARK: On the wire

    @Test func theNewStatusFieldsAreOptionalOnTheWire() throws {
        var status = RendererStatus(kind: "web", held: HeldUsage(seconds: 12.5, cpuSeconds: 0.25, keepsPicture: false))
        status.web = WebStatus(origin: "dgitem://item-x", entry: "index.html", itemKey: "k", dataStore: nil,
                               announcedFrameRate: 30, network: .init(allowed: false))
        status.web?.contentProcess = 4242
        let wallpaper = WallpaperState(source: "/s", kind: "web", title: "t", media: "/m", playbackFile: "/m", remuxed: false,
                                       muted: true, codec: "", videoWidth: 0, videoHeight: 0, frameRate: 0, duration: 0,
                                       position: 0, loopCount: 0, renderer: status, unloaded: "used 48 % of a core while held")
        let data = try JSONEncoder().encode(wallpaper)
        let decoded = try JSONDecoder().decode(WallpaperState.self, from: data)
        #expect(decoded == wallpaper)
        #expect(decoded.renderer?.held?.cpuSeconds == 0.25)
        #expect(decoded.renderer?.web?.contentProcess == 4242)
        // A reply of an agent that did not have them still decodes.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["unloaded"] = nil
        var renderer = try #require(object["renderer"] as? [String: Any])
        renderer["held"] = nil
        object["renderer"] = renderer
        let older = try JSONDecoder().decode(WallpaperState.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(older.unloaded == nil)
        #expect(older.renderer?.held == nil)
    }
}

@Suite("User properties: whole-number sliders")
struct WholeNumberSliderTests {
    private func properties(_ declarations: String) throws -> PropertySet {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"web","file":"index.html","general":{"properties":{\#(declarations)}}}"#)
        try scratch.write("item/index.html", "<html></html>")
        return PropertySet(item: try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get())
    }

    @Test func aSliderWithoutTheFractionFlagTakesWholeNumbersOnly() throws {
        // As `count` of the canvas test wallpaper: min 1, max 400, no "fraction".
        var set = try properties(#""count":{"type":"slider","min":1,"max":400,"value":60}"#)
        guard case .failure(let error) = set.apply(["count": .number(2.5)], replacing: false) else {
            Issue.record("2.5 was accepted by a slider of whole numbers")
            return
        }
        #expect(error.description.contains("whole numbers"), "\(error.description)")
        #expect(set.overrideValues.isEmpty)
        #expect(try set.apply(["count": .number(3)], replacing: false).get() == ["count"])
        #expect(set.payload().json.contains(#""value":3"#))
        #expect(set.states().first?.fraction == false)
    }

    @Test func theFlagOrAFractionalDeclarationAllowsFractions() throws {
        let set = try properties(#"""
        "flagged":{"type":"slider","min":0,"max":10,"value":2,"fraction":true},
        "stepped":{"type":"slider","min":0,"max":10,"value":2,"step":0.5},
        "fractionalDefault":{"type":"slider","value":1.5},
        "forbidden":{"type":"slider","min":0,"max":1,"value":0.5,"fraction":false}
        """#)
        #expect(try set.validate(name: "flagged", value: .number(2.25)).get().doubleValue == 2.25)
        #expect(try set.validate(name: "stepped", value: .number(2.25)).get().doubleValue == 2.25)
        #expect(try set.validate(name: "fractionalDefault", value: .number(0.1)).get().doubleValue == 0.1)
        guard case .failure = set.validate(name: "forbidden", value: .number(0.5)) else {
            Issue.record("an explicit \"fraction\": false took a fraction")
            return
        }
        let flags = Dictionary(uniqueKeysWithValues: set.states().map { ($0.name, $0.fraction) })
        #expect(flags == ["flagged": true, "stepped": true, "fractionalDefault": true, "forbidden": false])
    }

    @Test func aFractionalPresetValueOfAWholeNumberSliderIsSkippedAndNoted() throws {
        let scratch = try Scratch()
        try scratch.write("431960/1001/project.json", #"{"type":"web","file":"index.html","general":{"properties":{"count":{"type":"slider","min":1,"max":400,"value":60}}}}"#)
        try scratch.write("431960/1001/index.html", "x")
        try scratch.write("431960/2002/project.json", #"{"dependency":"1001","title":"Preset","preset":{"count":7.5}}"#)
        let set = PropertySet(item: try ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/2002").path).get())
        #expect(set.states().first?.value == .number(60))
        #expect(set.issues.contains { $0.contains("whole numbers") }, "\(set.issues)")
    }
}
