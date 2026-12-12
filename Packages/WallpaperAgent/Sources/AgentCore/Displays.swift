import Foundation

// Increment 7, capability `layout` (docs/02-architecture.md, "Increment 7 contract", section
// "Agent: displays"): what the agent knows about a display, the three layouts, the geometry of
// `span`, and the test hook that splits the one real display into several.

/// How the displays share their wallpapers.
public enum DisplayLayout: String, Codable, CaseIterable, Sendable {
    /// Each display its own wallpaper or playlist (the behaviour before increment 7).
    case separate
    /// One wallpaper or playlist on every display, each display drawing its own copy.
    case clone
    /// One wallpaper stretched across the bounding box of all displays; each shows its part.
    case span

    public static let `default` = DisplayLayout.separate
}

/// A rectangle in points. For `state.displays[].frame` and `state.span.frame` these are AppKit's
/// global coordinates (`NSScreen.frame`): the origin at the lower-left corner of the main display,
/// y upward. For `spanPart` the origin is the top-left corner of the bounding box, y downward.
public struct DisplayFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= minX && px < maxX && py >= minY && py < maxY
    }
}

/// A size in pixels.
public struct PixelSize: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// One display as the agent works with it: a real screen, or a part of one under the test hook
/// `DRIFTGLASS_TEST_SPLIT_DISPLAY`.
public struct DisplayDescription: Equatable, Sendable {
    /// CGDirectDisplayID; for a part of the split hook `SplitDisplays.idBase + i`.
    public var id: UInt32
    /// `CGDisplayCreateUUIDFromDisplayID`; `test-split-<i>` for a part of the split hook.
    public var uuid: String?
    /// The localized name of the screen; «Тестовый дисплей <i>» for a part.
    public var name: String
    /// Global points (AppKit's: origin at the lower-left corner of the main display, y up).
    public var frame: DisplayFrame
    /// The backing scale of the screen.
    public var backingScale: Double
    /// The physical pixels of the panel (or of the part), when known.
    public var panelPixels: PixelSize?
    public var main: Bool
    public var builtin: Bool
    /// The real display this is, or is a part of: its sleep is read from that one.
    public var physicalID: UInt32
    /// 1.1.1 touch-up: how many pictures a second the screen shows at most
    /// (`NSScreen.maximumFramesPerSecond`); nil when it is not known. A scene is never drawn faster.
    public var maximumFramesPerSecond: Int?

    public init(id: UInt32, uuid: String?, name: String, frame: DisplayFrame, backingScale: Double, panelPixels: PixelSize?,
                main: Bool, builtin: Bool, physicalID: UInt32? = nil, maximumFramesPerSecond: Int? = nil) {
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.id = id
        self.uuid = uuid
        self.name = name
        self.frame = frame
        self.backingScale = backingScale
        self.panelPixels = panelPixels
        self.main = main
        self.builtin = builtin
        self.physicalID = physicalID ?? id
    }

    /// Pixels per point the agent draws this display with: the backing scale, capped so that the
    /// frame fits into the panel (`LayerSizing.cappedScale`).
    public var scale: Double {
        LayerSizing.cappedScale(pointWidth: frame.width, pointHeight: frame.height, backingScale: backingScale,
                                panelPixelWidth: panelPixels.map { Double($0.width) },
                                panelPixelHeight: panelPixels.map { Double($0.height) })
    }

    /// What `state.displays[].pixels` reports: the panel's pixels when known, else points times
    /// the backing scale.
    public var pixels: PixelSize {
        panelPixels ?? PixelSize(width: Int((frame.width * backingScale).rounded()), height: Int((frame.height * backingScale).rounded()))
    }
}

/// The test hook `DRIFTGLASS_TEST_SPLIT_DISPLAY=<n>` (2 to 4, only together with
/// `DRIFTGLASS_TEST_HIDDEN_WINDOW=1`): the real display counts as `n` displays side by side, so
/// that the layouts, the slicing of `span` and hot-plug can be tested on a Mac with one display.
public enum SplitDisplays {
    public static let variable = "DRIFTGLASS_TEST_SPLIT_DISPLAY"
    /// What the variable takes.
    public static let variableRange = 2...4
    /// What `{"request":"test-displays","count":n}` takes: one more at the bottom, so that a test
    /// can also take the agent down to a single display.
    public static let requestRange = 1...4
    /// The display ids of the parts: `idBase + 1` to `idBase + n`, from left to right.
    public static let idBase: UInt32 = 0x7E57_0000

    /// The number of parts the variable asks for, or nil (not set, not a number of the range, or
    /// without the hidden test windows: the owner's screen is never split).
    public static func count(environment: [String: String]) -> Int? {
        guard let text = environment[variable], !text.isEmpty else { return nil }
        guard environment["DRIFTGLASS_TEST_HIDDEN_WINDOW"] == "1", let count = Int(text), variableRange.contains(count) else { return nil }
        return count
    }

    public static func isPart(_ id: UInt32) -> Bool {
        id > idBase && id <= idBase + UInt32(requestRange.upperBound)
    }

    /// `display` cut into `count` parts side by side. The point boundaries are the screen's width
    /// times i / n rounded, the pixel boundaries the panel's width times i / n rounded; the parts
    /// keep the screen's height, backing scale, its being the main and the built-in display (the
    /// first part is the main one), and read their sleep from it.
    public static func split(_ display: DisplayDescription, count: Int) -> [DisplayDescription] {
        let count = max(1, count)
        let pixels = display.pixels
        func pointEdge(_ index: Int) -> Double { (display.frame.width * Double(index) / Double(count)).rounded() }
        func pixelEdge(_ index: Int) -> Int { Int((Double(pixels.width) * Double(index) / Double(count)).rounded()) }
        return (0..<count).map { index in
            let x0 = pointEdge(index), x1 = pointEdge(index + 1)
            let frame = DisplayFrame(x: display.frame.x + x0, y: display.frame.y, width: x1 - x0, height: display.frame.height)
            return DisplayDescription(id: idBase + UInt32(index + 1), uuid: "test-split-\(index + 1)", name: "Тестовый дисплей \(index + 1)",
                                      frame: frame, backingScale: display.backingScale,
                                      panelPixels: PixelSize(width: pixelEdge(index + 1) - pixelEdge(index), height: pixels.height),
                                      main: display.main && index == 0, builtin: display.builtin, physicalID: display.physicalID)
        }
    }
}

/// The geometry of the layout `span`.
public enum SpanGeometry {
    /// The longest side, in pixels, a spanned wallpaper is drawn at; a larger bounding box is drawn
    /// smaller and scaled up.
    public static let maximumSide = 7680
    /// Test hook: a smaller maximum (256 to 7680), so that the scaling of a box that is too large
    /// can be seen on this Mac.
    public static let maximumSideVariable = "DRIFTGLASS_TEST_SPAN_MAX_SIDE"

    public static func maximumSide(environment: [String: String]) -> Int {
        guard let text = environment[maximumSideVariable], let value = Int(text), (256...maximumSide).contains(value) else { return maximumSide }
        return value
    }

    /// The bounding box of the frames, in the same coordinates.
    public static func box(_ frames: [DisplayFrame]) -> DisplayFrame {
        guard let first = frames.first else { return DisplayFrame(x: 0, y: 0, width: 0, height: 0) }
        var minX = first.minX, minY = first.minY, maxX = first.maxX, maxY = first.maxY
        for frame in frames.dropFirst() {
            minX = min(minX, frame.minX)
            minY = min(minY, frame.minY)
            maxX = max(maxX, frame.maxX)
            maxY = max(maxY, frame.maxY)
        }
        return DisplayFrame(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Where `frame` lies in `box`, in points from the box's top-left corner (y downward), both
    /// given in AppKit's global coordinates (y upward).
    public static func part(of frame: DisplayFrame, in box: DisplayFrame) -> DisplayFrame {
        DisplayFrame(x: frame.minX - box.minX, y: box.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// What a spanned wallpaper is drawn with: the largest pixels per point of the displays (so no
    /// display gets fewer pixels than it has), lowered until neither side of the box is longer
    /// than `maximumSide` pixels. `scaled` is true when it had to be lowered for that.
    public static func drawing(box: DisplayFrame, displays: [DisplayDescription],
                               maximumSide: Int = SpanGeometry.maximumSide) -> (scale: Double, pixels: PixelSize, scaled: Bool) {
        var scale = displays.map(\.scale).max() ?? 1
        guard box.width > 0, box.height > 0, scale > 0 else { return (1, PixelSize(width: 0, height: 0), false) }
        let limit = Double(maximumSide)
        var scaled = false
        if box.width * scale > limit + 0.5 || box.height * scale > limit + 0.5 {
            scale = min(limit / box.width, limit / box.height)
            scaled = true
        }
        let size = LayerSizing.pixelSize(pointWidth: box.width, pointHeight: box.height, scale: scale)
        return (scale, PixelSize(width: min(size.width, maximumSide), height: min(size.height, maximumSide)), scaled)
    }

    /// A point of the screen (AppKit's global coordinates, y up) in the box: points from its
    /// top-left corner, y down. Nil when the point is outside the box.
    public static func pointInBox(x: Double, y: Double, box: DisplayFrame) -> (x: Double, y: Double)? {
        guard box.contains(x: x, y: y) else { return nil }
        return (x - box.minX, box.maxY - y)
    }

    /// Of `panes` (each a rectangle in the box, from its top-left corner, y down), the one that
    /// holds the point of the box, with the point in that pane's own coordinates.
    public static func pane(at point: (x: Double, y: Double), in panes: [DisplayFrame]) -> (index: Int, x: Double, y: Double)? {
        for (index, pane) in panes.enumerated() where pane.contains(x: point.x, y: point.y) {
            return (index, point.x - pane.x, point.y - pane.y)
        }
        return nil
    }
}

/// Increment 7: `state.span`, while the layout is `span`: the bounding box, what the wallpaper is
/// drawn at, and whether a box beyond `SpanGeometry.maximumSide` was drawn smaller and scaled.
public struct SpanState: Codable, Equatable, Sendable {
    public var frame: DisplayFrame
    public var pixels: PixelSize
    public var scaled: Bool
    /// The displays of the span, in the order of their parts (left to right, then top to bottom).
    public var displays: [UInt32]

    public init(frame: DisplayFrame, pixels: PixelSize, scaled: Bool, displays: [UInt32]) {
        self.frame = frame
        self.pixels = pixels
        self.scaled = scaled
        self.displays = displays
    }
}

/// What `PersistedState` keeps of the layout `separate` while another layout is in force: each
/// display's own wallpaper or playlist comes back from it when the layout is `separate` again.
public struct SavedWallpapers: Codable, Equatable, Sendable {
    public var all: PersistedState.Entry?
    public var displays: [String: PersistedState.Entry]

    public init(all: PersistedState.Entry?, displays: [String: PersistedState.Entry]) {
        self.all = all
        self.displays = displays
    }
}
