import CoreGraphics
import Foundation

// Clicks on the desktop (docs/02-architecture.md, "Increment 4, finishing round: contract"). The
// agent watches the left mouse button with a global event monitor while a wallpaper that takes
// clicks is playing, and forwards a press when what it lands on is the desktop: Finder's desktop
// window or the agent's own wallpaper window. That decision is here, as a function of a window
// list, so that it can be tested with lists a test writes. Nothing in this file reads the screen.

/// One window as the window server lists it (`CGWindowListCopyWindowInfo`), with the fields that
/// are given without any permission: number, owner, level and bounds. No title.
public struct ScreenWindow: Equatable, Sendable {
    /// The window number (`kCGWindowNumber`).
    public var number: Int
    /// The bundle identifier of the application that owns it, or the name of its process when it
    /// has none (the window server itself is "Window Server").
    public var owner: String
    /// The window level (`kCGWindowLayer`).
    public var layer: Int
    /// In the window server's coordinates: points, origin at the top left of the main display,
    /// y grows downwards (`kCGWindowBounds`).
    public var bounds: CGRect
    /// 0 for a window that is fully transparent.
    public var alpha: Double

    public init(number: Int, owner: String, layer: Int, bounds: CGRect, alpha: Double = 1) {
        self.number = number
        self.owner = owner
        self.layer = layer
        self.bounds = bounds
        self.alpha = alpha
    }
}

/// Why a press was not forwarded (`state.clicks.lastIgnored`). Words, not window names: nothing
/// here says which application the owner clicked in.
public enum ClickIgnored: String, Codable, Equatable, Sendable {
    /// No wallpaper window of the agent that takes clicks is on screen at that place: another
    /// display, another Space, or the wallpaper there takes none.
    case noWallpaper = "no-wallpaper"
    /// A window of an application is on top there.
    case window
    /// The Dock.
    case dock
    /// The menu bar, a menu, or anything else at or above the menu bar's level (a panel, the
    /// lock screen).
    case menuBar = "menu-bar"
    /// A widget on the desktop.
    case widget
    /// The desktop was clicked, and the wallpaper could not take it at that moment (its page or
    /// its scene host was not ready, or the place is on the bars beside the picture).
    case notReady = "not-ready"
}

/// What a press landed on.
public enum ClickDecision: Equatable, Sendable {
    /// The desktop: the press goes to the wallpaper in this window of the agent.
    case forward(window: Int, because: Desktop)
    case ignore(ClickIgnored)

    /// Which of the cases that count as "the desktop" it was.
    public enum Desktop: String, Equatable, Sendable {
        /// Finder's desktop window (the icons) is what took the click.
        case finderDesktop = "finder-desktop"
        /// The agent's own wallpaper window is the topmost window there.
        case ownWindow = "own-window"
        /// What took the click lies behind the wallpaper window (the system's desktop picture):
        /// nothing in front of the wallpaper takes clicks there.
        case behindWallpaper = "behind-wallpaper"
    }
}

/// The decision "is this the desktop".
public enum DesktopClicks {
    public static let finder = "com.apple.finder"
    public static let dock = "com.apple.dock"
    public static let notificationCenter = "com.apple.notificationcenterui"
    public static let windowServer = "Window Server"

    /// The window levels the decision looks at (`CGWindowLevelForKey`). The defaults are the
    /// values of macOS; the agent passes what the system says.
    public struct Levels: Equatable, Sendable {
        /// `kCGDesktopIconWindowLevel`: where Finder's desktop window is.
        public var desktopIcon: Int
        /// `kCGDockWindowLevel`.
        public var dock: Int
        /// `kCGMainMenuWindowLevel`.
        public var mainMenu: Int

        public init(desktopIcon: Int = -2_147_483_603, dock: Int = 20, mainMenu: Int = 24) {
            self.desktopIcon = desktopIcon
            self.dock = dock
            self.mainMenu = mainMenu
        }
    }

    /// Decides what a press at `point` landed on.
    ///
    /// - `windows`: the windows on screen, front to back, as the window server lists them.
    /// - `wallpaperWindows`: the numbers of the agent's wallpaper windows whose wallpaper takes
    ///   clicks now.
    /// - `hit`: the number of the window the window server says a mouse-down at that place goes
    ///   to (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`, which follows the rules
    ///   of mouse-down hit-testing: a window that ignores mouse events, like the wallpaper
    ///   window itself or the see-through overlay of some other application, is passed over).
    ///   Nil when that is not known; the topmost window of the list that contains the point and
    ///   is not fully transparent is then taken for it, which can only err towards "not the
    ///   desktop".
    ///
    /// The press is for the wallpaper when the window that takes it is Finder's desktop window
    /// or the agent's own wallpaper window, or lies behind the wallpaper window (no Finder
    /// window in front of the wallpaper: the click fell through to the system's desktop
    /// picture). In every case a wallpaper window that takes clicks must be on screen at that
    /// place; that window is named in the answer.
    public static func decide(point: CGPoint, windows: [ScreenWindow], wallpaperWindows: Set<Int>, hit: Int?,
                              levels: Levels = Levels()) -> ClickDecision {
        // The wallpaper the click would be for: ours, on screen, at that place.
        guard let ownIndex = windows.firstIndex(where: { wallpaperWindows.contains($0.number) && $0.bounds.contains(point) }) else {
            return .ignore(.noWallpaper)
        }
        let own = windows[ownIndex]
        // The window that takes the click.
        var topIndex = hit.flatMap { number in windows.firstIndex { $0.number == number } }
        if topIndex == nil {
            topIndex = windows.firstIndex { candidate in
                guard candidate.bounds.contains(point), candidate.alpha > 0 else { return false }
                // The window server's own decorations around the desktop (the underlay of the
                // menu bar, the backstop) take no clicks.
                return !(candidate.owner == windowServer && candidate.layer < 0)
            }
        }
        guard let topIndex else { return .ignore(.noWallpaper) }
        let top = windows[topIndex]
        if wallpaperWindows.contains(top.number) {
            return .forward(window: own.number, because: .ownWindow)
        }
        if top.owner == finder, top.layer == levels.desktopIcon {
            return .forward(window: own.number, because: .finderDesktop)
        }
        if topIndex > ownIndex {
            return .forward(window: own.number, because: .behindWallpaper)
        }
        if top.layer >= levels.mainMenu { return .ignore(.menuBar) }
        if top.owner == dock, top.layer >= levels.dock { return .ignore(.dock) }
        if top.owner == notificationCenter, top.layer < 0 { return .ignore(.widget) }
        return .ignore(.window)
    }

    /// A point of AppKit's screen coordinates (origin at the bottom left of the main display, y
    /// grows upwards, as `NSEvent.mouseLocation`) in the window server's (origin at the top left
    /// of the main display, y grows downwards). `mainDisplayHeight` is the height of the main
    /// display in points. The same formula converts back.
    public static func flipped(_ point: CGPoint, mainDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: mainDisplayHeight - point.y)
    }
}

/// What the agent did with the mouse button so far (`state.clicks`; beyond the contract, so that
/// a real click can be told from a click that never arrived).
public struct ClickState: Codable, Equatable, Sendable {
    /// True while the global monitor for the left mouse button is installed: the rule `clicks`
    /// is on and a wallpaper that takes clicks is playing.
    public var monitoring: Bool
    /// True while the pointer's position is read for a wallpaper that reacts to it.
    public var pointer: Bool
    /// Presses of the left button the agent was told of since it started: by the monitor, and by
    /// the test hook `click` (`hookPresses` of them).
    public var presses: Int
    /// Presses that went to a wallpaper.
    public var forwarded: Int
    /// Presses that did not: they were not on the desktop.
    public var ignored: Int
    /// Why the last press that was not forwarded was not.
    public var lastIgnored: String?
    /// Presses that came from the test hook, not from the monitor. 0 in an agent that runs
    /// without `DRIFTGLASS_TEST_HOOKS`.
    public var hookPresses: Int

    public init(monitoring: Bool = false, pointer: Bool = false, presses: Int = 0, forwarded: Int = 0, ignored: Int = 0,
                lastIgnored: String? = nil, hookPresses: Int = 0) {
        self.monitoring = monitoring
        self.pointer = pointer
        self.presses = presses
        self.forwarded = forwarded
        self.ignored = ignored
        self.lastIgnored = lastIgnored
        self.hookPresses = hookPresses
    }
}

/// The left mouse button over a wallpaper, as a renderer is told.
public enum PointerButtonPhase: String, Equatable, Sendable {
    /// The button went down.
    case down
    /// It came up again: with the press before it, a click.
    case up
    /// The press ends without a release for the wallpaper (it stopped playing while the button
    /// was down): the button counts as up, and no click follows.
    case cancel
}
