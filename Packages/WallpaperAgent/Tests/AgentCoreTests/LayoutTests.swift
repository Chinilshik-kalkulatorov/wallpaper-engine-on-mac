import Foundation
import Testing
@testable import AgentCore

/// The displays of increment 7 without a screen: the split test hook, the geometry of `span`, the
/// requests `set-layout` and `test-displays`, the new fields of the status, what is saved, and the
/// client's commands.
@Suite("Layouts: split hook, span geometry, requests, status, saved state")
struct LayoutTests {
    /// The built-in display of this Mac: 1470x956 points, a panel of 2560x1664, backing scale 2.
    static let builtin = DisplayDescription(id: 1, uuid: "REAL-UUID", name: "Built-in Retina Display",
                                            frame: DisplayFrame(x: 0, y: 0, width: 1470, height: 956), backingScale: 2,
                                            panelPixels: PixelSize(width: 2560, height: 1664), main: true, builtin: true)

    // MARK: The split hook

    @Test func theSplitHookTakesTwoToFourAndOnlyWithTheHiddenWindows() {
        #expect(SplitDisplays.count(environment: [SplitDisplays.variable: "3", "DRIFTGLASS_TEST_HIDDEN_WINDOW": "1"]) == 3)
        #expect(SplitDisplays.count(environment: [SplitDisplays.variable: "3"]) == nil, "the owner's screen is never split")
        for text in ["1", "5", "two", "", "2.5"] {
            #expect(SplitDisplays.count(environment: [SplitDisplays.variable: text, "DRIFTGLASS_TEST_HIDDEN_WINDOW": "1"]) == nil, "\(text)")
        }
        #expect(SplitDisplays.count(environment: [:]) == nil)
        #expect(SplitDisplays.requestRange == 1...4 && SplitDisplays.variableRange == 2...4)
    }

    @Test func theRealDisplayIsCutIntoPartsSideBySide() {
        for count in 1...4 {
            let parts = SplitDisplays.split(Self.builtin, count: count)
            #expect(parts.count == count)
            #expect(parts.map(\.uuid) == (1...count).map { "test-split-\($0)" })
            #expect(parts.map(\.name) == (1...count).map { "Тестовый дисплей \($0)" })
            #expect(parts.map(\.id) == (1...count).map { SplitDisplays.idBase + UInt32($0) })
            #expect(parts.allSatisfy { SplitDisplays.isPart($0.id) } && !SplitDisplays.isPart(1))
            // The frames divide the screen without a gap, and so do the pixels.
            #expect(parts.first?.frame.x == 0 && parts.last?.frame.maxX == 1470)
            for (left, right) in zip(parts, parts.dropFirst()) { #expect(left.frame.maxX == right.frame.x) }
            #expect(parts.allSatisfy { $0.frame.y == 0 && $0.frame.height == 956 && $0.pixels.height == 1664 })
            #expect(parts.map(\.pixels.width).reduce(0, +) == 2560)
            #expect(parts.map(\.main) == [true] + Array(repeating: false, count: count - 1))
            #expect(parts.allSatisfy { $0.builtin && $0.physicalID == 1 && $0.backingScale == 2 })
        }
        let three = SplitDisplays.split(Self.builtin, count: 3)
        #expect(three.map(\.frame.width) == [490, 490, 490] && three.map(\.pixels.width) == [853, 854, 853])
        let four = SplitDisplays.split(Self.builtin, count: 4)
        #expect(four.map(\.frame.x) == [0, 368, 735, 1103], "\(four.map(\.frame.x))")
    }

    @Test func aDisplayReportsItsPanelAsItsPixelsAndDrawsWithTheCappedScale() {
        #expect(Self.builtin.pixels == PixelSize(width: 2560, height: 1664))
        // The height limits it: 1664 / 956.
        #expect(abs(Self.builtin.scale - 1664.0 / 956) < 1e-9)
        var unknown = Self.builtin
        unknown.panelPixels = nil
        #expect(unknown.pixels == PixelSize(width: 2940, height: 1912) && unknown.scale == 2)
    }

    // MARK: Span geometry

    @Test func theBoxHoldsEveryDisplayAndEachPartIsCountedFromItsTopLeft() {
        // A display to the right and one above the main one (AppKit's coordinates, y up).
        let frames = [DisplayFrame(x: 0, y: 0, width: 1470, height: 956), DisplayFrame(x: 1470, y: -124, width: 1920, height: 1080),
                      DisplayFrame(x: 200, y: 956, width: 1000, height: 500)]
        let box = SpanGeometry.box(frames)
        #expect(box == DisplayFrame(x: 0, y: -124, width: 3390, height: 1580))
        #expect(SpanGeometry.part(of: frames[0], in: box) == DisplayFrame(x: 0, y: 500, width: 1470, height: 956))
        #expect(SpanGeometry.part(of: frames[1], in: box) == DisplayFrame(x: 1470, y: 500, width: 1920, height: 1080))
        #expect(SpanGeometry.part(of: frames[2], in: box) == DisplayFrame(x: 200, y: 0, width: 1000, height: 500))
        #expect(SpanGeometry.box([]) == DisplayFrame(x: 0, y: 0, width: 0, height: 0))
    }

    @Test func aSpanIsDrawnWithTheSharpestDisplayAndAtMost7680PixelsASide() {
        // The parts of the split hook: the box is the screen, drawn as one display would be.
        let parts = SplitDisplays.split(Self.builtin, count: 3)
        var drawing = SpanGeometry.drawing(box: SpanGeometry.box(parts.map(\.frame)), displays: parts)
        #expect(drawing.pixels == PixelSize(width: 2559, height: 1664) && !drawing.scaled, "\(drawing)")
        // Two 5K displays side by side: 2 x 2560 points at scale 2 would be 10240 pixels wide.
        let left = DisplayDescription(id: 2, uuid: nil, name: "5K", frame: DisplayFrame(x: 0, y: 0, width: 2560, height: 1440), backingScale: 2,
                                      panelPixels: PixelSize(width: 5120, height: 2880), main: true, builtin: false)
        var right = left
        right.id = 3
        right.frame.x = 2560
        drawing = SpanGeometry.drawing(box: SpanGeometry.box([left.frame, right.frame]), displays: [left, right])
        #expect(drawing.scaled && drawing.pixels == PixelSize(width: 7680, height: 2160), "\(drawing)")
        #expect(abs(drawing.scale - 1.5) < 1e-9)
        // A built-in display next to a 1080p one: the sharper one decides.
        let plain = DisplayDescription(id: 4, uuid: nil, name: "1080p", frame: DisplayFrame(x: 1470, y: 0, width: 1920, height: 1080), backingScale: 1,
                                       panelPixels: PixelSize(width: 1920, height: 1080), main: false, builtin: false)
        drawing = SpanGeometry.drawing(box: SpanGeometry.box([Self.builtin.frame, plain.frame]), displays: [Self.builtin, plain])
        #expect(!drawing.scaled && drawing.pixels.width == Int((3390 * 1664.0 / 956).rounded()), "\(drawing)")
        // The test hook's smaller maximum.
        drawing = SpanGeometry.drawing(box: SpanGeometry.box(parts.map(\.frame)), displays: parts, maximumSide: 1024)
        #expect(drawing.scaled && drawing.pixels == PixelSize(width: 1024, height: 666), "\(drawing)")
        #expect(SpanGeometry.maximumSide(environment: [SpanGeometry.maximumSideVariable: "1024"]) == 1024)
        #expect(SpanGeometry.maximumSide(environment: [SpanGeometry.maximumSideVariable: "100"]) == 7680)
        #expect(SpanGeometry.maximumSide(environment: [:]) == 7680)
    }

    @Test func thePointerIsMappedIntoTheBoxAndToThePaneUnderIt() throws {
        let parts = SplitDisplays.split(Self.builtin, count: 3)
        let box = SpanGeometry.box(parts.map(\.frame))
        // AppKit's y is up: 900 points up is 56 points from the top.
        let point = try #require(SpanGeometry.pointInBox(x: 1000, y: 900, box: box))
        #expect(point.x == 1000 && point.y == 56)
        #expect(SpanGeometry.pointInBox(x: 1470, y: 10, box: box) == nil)
        let panes = parts.map { SpanGeometry.part(of: $0.frame, in: box) }
        let place = try #require(SpanGeometry.pane(at: point, in: panes))
        #expect(place.index == 2 && place.x == 20 && place.y == 56)
        #expect(SpanGeometry.pane(at: (x: 10, y: 10), in: panes)?.index == 0)
        #expect(SpanGeometry.pane(at: (x: 2000, y: 10), in: panes) == nil)
    }

    @Test func aPaneOfASpanTargetHasItsOwnSizeAndScale() {
        var target = RenderTarget(pointWidth: 1470, pointHeight: 956, scale: 1.74, frameRate: 24, sceneScale: 0.75)
        target.panes = [SpanPane(display: 7, frame: DisplayFrame(x: 0, y: 0, width: 490, height: 956), scale: 2),
                        SpanPane(display: 8, frame: DisplayFrame(x: 490, y: 0, width: 980, height: 956), scale: 1)]
        let second = target.paneTarget(1)
        #expect(second.pointWidth == 980 && second.pointHeight == 956 && second.scale == 1 && second.pixelWidth == 980)
        #expect(second.frameRate == 24 && second.sceneScale == 0.75 && second.panes.isEmpty)
        #expect(target.paneTarget(5) == target)
    }

    // MARK: Requests

    @Test func setLayoutTakesTheThreeNames() throws {
        for layout in DisplayLayout.allCases {
            let request = try ControlRequest.parse(line: #"{"request":"set-layout","layout":"\#(layout.rawValue)"}"#).get()
            #expect(request == .setLayout(layout: layout) && request.name == "set-layout")
            #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        }
        for bad in [#"{"request":"set-layout"}"#, #"{"request":"set-layout","layout":"stretch"}"#, #"{"request":"set-layout","layout":3}"#,
                    #"{"request":"set-layout","layout":null}"#] {
            guard case .failure(let error) = ControlRequest.parse(line: bad) else {
                Issue.record("accepted \(bad)")
                continue
            }
            #expect(error.code == .badRequest && error.message.contains("separate, clone, span"), "\(error.message)")
        }
        #expect(DisplayLayout.default == .separate)
    }

    @Test func testDisplaysTakesAWholeNumberFromOneToFour() throws {
        let request = try ControlRequest.parse(line: #"{"request":"test-displays","count":3}"#).get()
        #expect(request == .testDisplays(count: 3) && request.name == "test-displays")
        #expect(try ControlRequest.parse(line: request.encodedLine()).get() == request)
        for bad in ["0", "5", "2.5", "true", "\"2\""] {
            guard case .failure(let error) = ControlRequest.parse(line: #"{"request":"test-displays","count":\#(bad)}"#) else {
                Issue.record("accepted \(bad)")
                continue
            }
            #expect(error.message.contains("from 1 to 4"), "\(error.message)")
        }
    }

    @Test func theClientHasLayoutSetLayoutAndTestDisplays() throws {
        func parse(_ arguments: [String]) throws -> ClientInvocation {
            try ClientInvocation.parse(arguments, currentDirectory: "/tmp", home: "/Users/x")
        }
        #expect(try parse(["layout"]).action == .layout)
        #expect(try parse(["set-layout", "span"]).action == .request(.setLayout(layout: .span)))
        #expect(try parse(["test-displays", "2"]).action == .request(.testDisplays(count: 2)))
        #expect(throws: UsageError.self) { try parse(["set-layout"]) }
        #expect(throws: UsageError.self) { try parse(["set-layout", "stretch"]) }
        #expect(throws: UsageError.self) { try parse(["test-displays", "9"]) }
        #expect(throws: UsageError.self) { try parse(["set-layout", "span", "--display", "1"]) }
        #expect(try parse(["set-layout", "clone"]).effectiveTimeout > 600, "a new layout may load every display's wallpaper")
        #expect(ClientInvocation.usage.contains("set-layout separate|clone|span"))
    }

    @Test func theCapabilityIsAnnounced() {
        #expect(AgentCapability.names(sceneHostAvailable: true).contains("layout"))
        #expect(AgentCapability.layout.rawValue == "layout")
    }

    // MARK: Status and saved state

    @Test func theDisplayFieldsAndTheLayoutAreInTheStatus() throws {
        var display = DisplayState(id: 7, uuid: "test-split-1", name: "Тестовый дисплей 1", pointWidth: 490, pointHeight: 956, layerScale: 1.74,
                                   layerPixelWidth: 853, layerPixelHeight: 1664, windowNumber: 12, windowVisible: true, wallpaper: nil,
                                   playing: false, pauseReasons: [], error: nil)
        display.frame = DisplayFrame(x: 0, y: 0, width: 490, height: 956)
        display.pixels = PixelSize(width: 853, height: 1664)
        display.main = true
        display.builtin = true
        display.spanPart = DisplayFrame(x: 0, y: 0, width: 490, height: 956)
        let state = AgentState(pid: 1, level: "desktop", levelValue: -1, displays: [display], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0),
                               layout: "span", span: SpanState(frame: DisplayFrame(x: 0, y: 0, width: 1470, height: 956), pixels: PixelSize(width: 2559, height: 1664),
                                                               scaled: false, displays: [7]),
                               displayChanges: 2, testSplitDisplays: 3)
        let line = ControlReply(failure: nil, state: state).encodedLine()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let stateObject = try #require(object["state"] as? [String: Any])
        #expect(stateObject["layout"] as? String == "span" && stateObject["displayChanges"] as? Int == 2 && stateObject["testSplitDisplays"] as? Int == 3)
        let first = try #require((stateObject["displays"] as? [[String: Any]])?.first)
        #expect(first["uuid"] as? String == "test-split-1" && first["name"] as? String == "Тестовый дисплей 1")
        #expect((first["frame"] as? [String: Any])?["width"] as? Double == 490 && (first["pixels"] as? [String: Any])?["width"] as? Int == 853)
        #expect(first["main"] as? Bool == true && first["builtin"] as? Bool == true && first["spanPart"] != nil)
        #expect(try ControlReply.decode(line: line).state == state)
    }

    @Test func theLayoutAndWhatSeparateKeptAreSaved() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var state = PersistedState()
        state.layout = .clone
        state.all = PersistedState.Entry(path: "/w/shared")
        state.separate = SavedWallpapers(all: nil, displays: ["test-split-1": PersistedState.Entry(path: "/w/own")])
        try state.save(to: url)
        let loaded = try PersistedState.load(from: url)
        #expect(loaded == state && loaded.layout == .clone && loaded.separate?.displays["test-split-1"]?.path == "/w/own")
        // A file of 0.6.1 says nothing about it: the layout is separate.
        let old = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"version":1,"displays":{}}"#.utf8))
        #expect(old.layout == nil && old.separate == nil)
    }
}
