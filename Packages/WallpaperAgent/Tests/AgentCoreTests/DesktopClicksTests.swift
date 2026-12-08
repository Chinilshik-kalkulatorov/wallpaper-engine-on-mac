import CoreGraphics
import Foundation
import Testing
@testable import AgentCore

/// The decision "was this press on the desktop" (docs/02-architecture.md, "Clicks on the
/// desktop"), with window lists written here. The lists follow what was measured on this Mac
/// (NOTES.md, E3 and "Clicks on the desktop"): on a desktop Space, front to back, the menu bar
/// (the window server, level 24), the Dock (level 20), application windows (level 0), the widgets
/// (Notification Center, desktop+22), the underlay of the menu bar (the window server,
/// desktop+21), Finder's desktop window (desktop+20), the agent's wallpaper window (desktop+0),
/// the system's desktop picture (the Dock, desktop-1) and the backstop (desktop-3).
@Suite("Clicks on the desktop: the decision")
struct DesktopClicksTests {
    static let desktop = -2_147_483_623
    static let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    /// A second display to the right of the first.
    static let second = CGRect(x: 1470, y: 0, width: 1920, height: 1080)

    static let menuBar = ScreenWindow(number: 30, owner: "Window Server", layer: 24, bounds: CGRect(x: 0, y: 0, width: 1470, height: 33))
    static let statusItem = ScreenWindow(number: 31, owner: "com.apple.controlcenter", layer: 25, bounds: CGRect(x: 1300, y: 0, width: 40, height: 33))
    static let dock = ScreenWindow(number: 40, owner: "com.apple.dock", layer: 20, bounds: CGRect(x: 300, y: 880, width: 870, height: 76))
    static let browser = ScreenWindow(number: 50, owner: "com.apple.Safari", layer: 0, bounds: CGRect(x: 200, y: 100, width: 800, height: 500))
    static let widget = ScreenWindow(number: 60, owner: "com.apple.notificationcenterui", layer: desktop + 22,
                                     bounds: CGRect(x: 40, y: 120, width: 340, height: 160))
    static let underlay = ScreenWindow(number: 61, owner: "Window Server", layer: desktop + 21, bounds: CGRect(x: 0, y: 0, width: 1470, height: 81))
    static let finderDesktop = ScreenWindow(number: 62, owner: "com.apple.finder", layer: desktop + 20, bounds: screen)
    static let wallpaper = ScreenWindow(number: 70, owner: "driftglass-agent", layer: desktop, bounds: screen)
    static let systemPicture = ScreenWindow(number: 80, owner: "com.apple.dock", layer: desktop - 1, bounds: screen)
    static let backstop = ScreenWindow(number: 81, owner: "Window Server", layer: desktop - 3, bounds: screen)

    /// The desktop Space of one display.
    static func desktopSpace(finder: Bool = true, front: [ScreenWindow] = []) -> [ScreenWindow] {
        front + [menuBar, statusItem, dock, browser, widget, underlay] + (finder ? [finderDesktop] : []) + [wallpaper, systemPicture, backstop]
    }

    /// The window the window server would name for a mouse-down at `point`: the topmost one of
    /// the list that contains it, passing over those that take no clicks. That is what
    /// `NSWindow.windowNumber(at:belowWindowWithWindowNumber:)` gave on this Mac (NOTES.md).
    static func hit(_ point: CGPoint, in windows: [ScreenWindow], passingOver: Set<Int> = []) -> Int? {
        let clickThrough: Set<Int> = passingOver.union([underlay.number, wallpaper.number, 71])
        return windows.first { $0.bounds.contains(point) && !clickThrough.contains($0.number) && $0.alpha > 0 }?.number
    }

    /// Both ways of asking: with the window server's answer, and from the list alone.
    static func decisions(_ point: CGPoint, _ windows: [ScreenWindow], own: Set<Int> = [70],
                          passingOver: Set<Int> = []) -> (hit: ClickDecision, list: ClickDecision) {
        (DesktopClicks.decide(point: point, windows: windows, wallpaperWindows: own, hit: hit(point, in: windows, passingOver: passingOver)),
         DesktopClicks.decide(point: point, windows: windows, wallpaperWindows: own, hit: nil))
    }

    // MARK: The cases of the contract

    @Test func aClickOnTheEmptyDesktopIsForTheWallpaper() {
        let both = Self.decisions(CGPoint(x: 1200, y: 700), Self.desktopSpace())
        #expect(both.hit == .forward(window: 70, because: .finderDesktop))
        #expect(both.list == .forward(window: 70, because: .finderDesktop))
        // Under the menu bar's underlay too: it is a decoration of the window server and takes
        // no clicks (icons there can be clicked).
        let high = Self.decisions(CGPoint(x: 900, y: 60), Self.desktopSpace())
        #expect(high.hit == .forward(window: 70, because: .finderDesktop) && high.list == high.hit)
    }

    @Test func aClickOnAnApplicationWindowIsNot() {
        let both = Self.decisions(CGPoint(x: 400, y: 300), Self.desktopSpace())
        #expect(both.hit == .ignore(.window) && both.list == .ignore(.window))
    }

    @Test func aClickOnTheDockIsNot() {
        let both = Self.decisions(CGPoint(x: 700, y: 900), Self.desktopSpace())
        #expect(both.hit == .ignore(.dock) && both.list == .ignore(.dock))
    }

    @Test func aClickOnTheMenuBarIsNot() {
        let both = Self.decisions(CGPoint(x: 700, y: 10), Self.desktopSpace())
        #expect(both.hit == .ignore(.menuBar) && both.list == .ignore(.menuBar))
        // An item in the menu bar (level 25) and anything above it, like an open menu.
        let item = Self.decisions(CGPoint(x: 1310, y: 10), Self.desktopSpace())
        #expect(item.hit == .ignore(.menuBar) && item.list == .ignore(.menuBar))
        let menu = ScreenWindow(number: 32, owner: "com.apple.finder", layer: 101, bounds: CGRect(x: 60, y: 33, width: 240, height: 300))
        let open = Self.decisions(CGPoint(x: 100, y: 200), Self.desktopSpace(front: [menu]))
        #expect(open.hit == .ignore(.menuBar) && open.list == .ignore(.menuBar), "a menu of Finder is not Finder's desktop")
    }

    @Test func aClickOnADesktopWidgetIsNot() {
        let both = Self.decisions(CGPoint(x: 100, y: 200), Self.desktopSpace())
        #expect(both.hit == .ignore(.widget) && both.list == .ignore(.widget))
    }

    @Test func aClickOnAnotherDisplayIsForTheWallpaperOfThatDisplayOrForNone() {
        let secondDesktop = ScreenWindow(number: 63, owner: "com.apple.finder", layer: Self.desktop + 20, bounds: Self.second)
        let secondPicture = ScreenWindow(number: 82, owner: "com.apple.dock", layer: Self.desktop - 1, bounds: Self.second)
        let point = CGPoint(x: 2000, y: 500)
        // No wallpaper window of ours on that display.
        var windows = [Self.menuBar, Self.dock, Self.browser, Self.finderDesktop, secondDesktop, Self.wallpaper, Self.systemPicture, secondPicture]
        var both = Self.decisions(point, windows)
        #expect(both.hit == .ignore(.noWallpaper) && both.list == .ignore(.noWallpaper))
        // A wallpaper window of ours there, whose wallpaper takes no clicks (a video): the same.
        let secondWallpaper = ScreenWindow(number: 71, owner: "driftglass-agent", layer: Self.desktop, bounds: Self.second)
        windows = [Self.menuBar, Self.dock, Self.browser, Self.finderDesktop, secondDesktop, Self.wallpaper, secondWallpaper,
                   Self.systemPicture, secondPicture]
        both = Self.decisions(point, windows, own: [70])
        #expect(both.hit == .ignore(.noWallpaper) && both.list == .ignore(.noWallpaper))
        // And one that does: the click is for that window, not for the first display's.
        both = Self.decisions(point, windows, own: [70, 71])
        #expect(both.hit == .forward(window: 71, because: .finderDesktop) && both.list == both.hit)
        #expect(Self.decisions(CGPoint(x: 1200, y: 700), windows, own: [70, 71]).hit == .forward(window: 70, because: .finderDesktop))
    }

    @Test func aClickOnOurWindowWithNoFinderWindowAboveItIsForTheWallpaper() {
        let windows = Self.desktopSpace(finder: false)
        let point = CGPoint(x: 1200, y: 700)
        // The wallpaper window ignores mouse events, so the window server names what lies behind
        // it: the system's desktop picture.
        #expect(Self.hit(point, in: windows) == 80)
        let both = Self.decisions(point, windows)
        #expect(both.hit == .forward(window: 70, because: .behindWallpaper))
        // From the list alone the wallpaper window is the topmost one there.
        #expect(both.list == .forward(window: 70, because: .ownWindow))
        // And should the window server ever name the wallpaper window itself.
        #expect(DesktopClicks.decide(point: point, windows: windows, wallpaperWindows: [70], hit: 70) == .forward(window: 70, because: .ownWindow))
        // The other windows still take their clicks without Finder.
        #expect(Self.decisions(CGPoint(x: 400, y: 300), windows).hit == .ignore(.window))
        #expect(Self.decisions(CGPoint(x: 100, y: 200), windows).hit == .ignore(.widget))
    }

    // MARK: What the window list alone cannot say

    /// Measured on this Mac: an application keeps see-through windows over the whole screen at
    /// levels 25, 27 and 1000, opaque as far as the list says. The window server passes them
    /// over for a mouse-down; the list alone cannot know, and then says "a window" (it can only
    /// err towards not forwarding).
    @Test func aSeeThroughOverlayOfAnotherApplicationDoesNotHideTheDesktopFromTheWindowServer() {
        let overlays = [ScreenWindow(number: 11, owner: "com.example.overlay", layer: 1000, bounds: Self.screen),
                        ScreenWindow(number: 12, owner: "com.example.overlay", layer: 27, bounds: Self.screen)]
        let windows = Self.desktopSpace(front: overlays)
        let both = Self.decisions(CGPoint(x: 1200, y: 700), windows, passingOver: [11, 12])
        #expect(both.hit == .forward(window: 70, because: .finderDesktop))
        #expect(both.list == .ignore(.menuBar), "from the list alone the overlay is in the way")
        // The overlay does not make a window underneath it the desktop either.
        #expect(Self.decisions(CGPoint(x: 400, y: 300), windows, passingOver: [11, 12]).hit == .ignore(.window))
    }

    @Test func aFullyTransparentWindowIsPassedOverInTheList() {
        let ghost = ScreenWindow(number: 13, owner: "com.example.editor", layer: 0, bounds: Self.screen, alpha: 0)
        let both = Self.decisions(CGPoint(x: 1200, y: 700), Self.desktopSpace(front: [ghost]))
        #expect(both.hit == .forward(window: 70, because: .finderDesktop) && both.list == both.hit)
    }

    @Test func aWindowTheServerNamesThatIsNotInTheListFallsBackToTheList() {
        let windows = Self.desktopSpace()
        #expect(DesktopClicks.decide(point: CGPoint(x: 1200, y: 700), windows: windows, wallpaperWindows: [70], hit: 9999)
            == .forward(window: 70, because: .finderDesktop))
        #expect(DesktopClicks.decide(point: CGPoint(x: 400, y: 300), windows: windows, wallpaperWindows: [70], hit: 9999) == .ignore(.window))
    }

    // MARK: Where the wallpaper is not on screen, or not on top

    @Test func inAFullScreenSpaceOrBehindTheLockScreenNothingIsForwarded() {
        // A full-screen Space: the wallpaper window is not on screen there.
        let backdrop = ScreenWindow(number: 83, owner: "com.apple.dock", layer: Self.desktop + 1, bounds: Self.screen)
        let editor = ScreenWindow(number: 51, owner: "com.example.editor", layer: 0, bounds: CGRect(x: 0, y: 33, width: 1470, height: 923))
        let fullScreen = [Self.menuBar, editor, backdrop, Self.systemPicture, Self.backstop]
        var both = Self.decisions(CGPoint(x: 700, y: 500), fullScreen)
        #expect(both.hit == .ignore(.noWallpaper) && both.list == .ignore(.noWallpaper))
        // The lock screen: a shield of the window server above everything.
        let shield = ScreenWindow(number: 5, owner: "Window Server", layer: 2_147_483_646, bounds: Self.screen)
        let login = ScreenWindow(number: 6, owner: "com.apple.loginwindow", layer: 2000, bounds: Self.screen)
        both = Self.decisions(CGPoint(x: 1200, y: 700), Self.desktopSpace(front: [shield, login]))
        #expect(both.hit == .ignore(.menuBar) && both.list == .ignore(.menuBar))
    }

    /// The test hook that hides the wallpaper window below the system's desktop picture: with
    /// Finder's desktop window on screen a click on the desktop still counts (the wallpaper
    /// window is on screen at that place); without it the system's picture is in front.
    @Test func aWallpaperWindowBelowTheSystemPicture() {
        let hidden = ScreenWindow(number: 70, owner: "driftglass-agent", layer: Self.desktop - 2, bounds: Self.screen)
        let point = CGPoint(x: 1200, y: 700)
        var windows = [Self.menuBar, Self.dock, Self.browser, Self.finderDesktop, Self.systemPicture, hidden, Self.backstop]
        #expect(Self.decisions(point, windows).hit == .forward(window: 70, because: .finderDesktop))
        windows = [Self.menuBar, Self.dock, Self.browser, Self.systemPicture, hidden, Self.backstop]
        let both = Self.decisions(point, windows)
        #expect(both.hit == .ignore(.window) && both.list == .ignore(.window))
    }

    @Test func noWallpaperThatTakesClicksMeansNothingIsForwarded() {
        let both = Self.decisions(CGPoint(x: 1200, y: 700), Self.desktopSpace(), own: [])
        #expect(both.hit == .ignore(.noWallpaper) && both.list == .ignore(.noWallpaper))
        #expect(DesktopClicks.decide(point: CGPoint(x: 1, y: 1), windows: [], wallpaperWindows: [70], hit: nil) == .ignore(.noWallpaper))
    }

    @Test func aWindowOfFinderThatIsNotTheDesktopIsAWindow() {
        // A Finder window (level 0) over the desktop.
        let folder = ScreenWindow(number: 52, owner: "com.apple.finder", layer: 0, bounds: CGRect(x: 1050, y: 600, width: 300, height: 200))
        let both = Self.decisions(CGPoint(x: 1200, y: 700), Self.desktopSpace(front: [folder]))
        #expect(both.hit == .ignore(.window) && both.list == .ignore(.window))
        // The level is the system's: another value for it is taken as given.
        let levels = DesktopClicks.Levels(desktopIcon: -100, dock: 20, mainMenu: 24)
        let odd = ScreenWindow(number: 62, owner: "com.apple.finder", layer: -100, bounds: Self.screen)
        let lowWallpaper = ScreenWindow(number: 70, owner: "driftglass-agent", layer: -120, bounds: Self.screen)
        #expect(DesktopClicks.decide(point: CGPoint(x: 5, y: 500), windows: [odd, lowWallpaper], wallpaperWindows: [70], hit: 62, levels: levels)
            == .forward(window: 70, because: .finderDesktop))
    }

    @Test func theEdgesOfAWindowBelongToItAsRectanglesDo() {
        let windows = Self.desktopSpace()
        // The browser covers x 200..<1000.
        #expect(Self.decisions(CGPoint(x: 999.5, y: 300), windows).hit == .ignore(.window))
        #expect(Self.decisions(CGPoint(x: 1000, y: 300), windows).hit == .forward(window: 70, because: .finderDesktop))
        // Off the screen altogether.
        #expect(Self.decisions(CGPoint(x: -5, y: 300), windows).hit == .ignore(.noWallpaper))
    }

    // MARK: Coordinates

    @Test func screenCoordinatesTurnIntoTheWindowServersAndBack() {
        // AppKit: origin at the bottom left of the main display. The window server: top left.
        #expect(DesktopClicks.flipped(CGPoint(x: 100, y: 956), mainDisplayHeight: 956) == CGPoint(x: 100, y: 0))
        #expect(DesktopClicks.flipped(CGPoint(x: 100, y: 0), mainDisplayHeight: 956) == CGPoint(x: 100, y: 956))
        // A display above the main one has larger y in AppKit and negative y for the window server.
        #expect(DesktopClicks.flipped(CGPoint(x: 10, y: 1500), mainDisplayHeight: 956) == CGPoint(x: 10, y: -544))
        let point = CGPoint(x: 321.5, y: 77.25)
        #expect(DesktopClicks.flipped(DesktopClicks.flipped(point, mainDisplayHeight: 956), mainDisplayHeight: 956) == point)
    }
}

/// The rule `clicks`, the capability and the status block.
@Suite("Clicks on the desktop: rule, capability, status")
struct ClickRuleTests {
    @Test func theRuleIsOnByDefaultAndIsReportedWithTheOthers() throws {
        #expect(AgentRules().clicks)
        // Round 2 of 1.0.0 added the playback rules and the quality rules to the seven of before.
        #expect(AgentRules.names.contains("clicks") && Array(AgentRules.names.prefix(7))
            == ["onBattery", "lowPowerMode", "fps", "sceneScale", "pauseWhenCovered", "clicks", "audio"])
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(AgentRules())) as? [String: Any])
        #expect(object["clicks"] as? Bool == true && Set(object.keys).isSubset(of: Set(AgentRules.names)))
        // What an agent of increment 4 saved has no such name: the default.
        let old = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"onBattery":"pause","lowPowerMode":"keep","fps":24,"sceneScale":1,"pauseWhenCovered":false}"#.utf8))
        #expect(old.clicks && old.onBattery == .pause && old.fps == 24 && !old.pauseWhenCovered)
        let off = try JSONDecoder().decode(AgentRules.self, from: Data(#"{"clicks":false}"#.utf8))
        #expect(!off.clicks && off.fps == 30)
        // A value that is no boolean keeps the default.
        #expect(try JSONDecoder().decode(AgentRules.self, from: Data(#"{"clicks":"no"}"#.utf8)).clicks)
    }

    @Test func setRulesTakesTrueFalseAndNull() throws {
        func parse(_ object: [String: Any]) -> Result<RuleChanges, Failure> { RuleChanges.parse(object) }
        let off = try parse(["clicks": false]).get()
        #expect(off == RuleChanges(clicks: false))
        let rules = off.applied(to: AgentRules())
        #expect(!rules.clicks && rules.differences(from: AgentRules()) == ["clicks"])
        #expect(try parse(["clicks": true]).get().applied(to: rules) == AgentRules())
        #expect(try parse(["clicks": NSNull()]).get().applied(to: rules).clicks, "null: back to the default")
        #expect(try parse(["clicks": false, "fps": 24]).get().applied(to: AgentRules()) == AgentRules(fps: 24, clicks: false))
        for wrong in [1 as Any, "false", 0.5, [true]] {
            guard case .failure(let failure) = parse(["clicks": wrong]) else {
                Issue.record("\(wrong) was taken")
                continue
            }
            #expect(failure.code == .invalidProperty && failure.message.hasPrefix("rule \"clicks\" takes true or false, not "), "\(failure.message)")
        }
        // The wire form and back.
        let line = ControlRequest.setRules(rules: RuleChanges(clicks: false, resets: ["fps"])).encodedLine()
        #expect(try ControlRequest.parse(line: line).get() == .setRules(rules: RuleChanges(clicks: false, resets: ["fps"])), "\(line)")
        #expect(try ControlRequest.parse(line: #"{"request":"set-rules","rules":{"clicks":true}}"#).get() == .setRules(rules: RuleChanges(clicks: true)))
    }

    @Test func theClientSetsTheRule() throws {
        func parse(_ arguments: String...) throws -> ClientInvocation {
            try ClientInvocation.parse(arguments, currentDirectory: "/work", home: "/home/u")
        }
        #expect(try parse("set-rules", "clicks=false").action == .request(.setRules(rules: RuleChanges(clicks: false))))
        #expect(try parse("set-rules", "clicks=null", "fps=24").action == .request(.setRules(rules: RuleChanges(fps: 24, resets: ["clicks"]))))
        #expect(throws: UsageError.self) { try parse("set-rules", "clicks=sometimes") }
        #expect(ClientInvocation.usage.contains("clicks=true|false"))
    }

    @Test func theCapabilityIsAnnouncedAndTheStatusBlockIsOptional() throws {
        #expect(AgentCapability.names(sceneHostAvailable: false).contains("clicks"))
        #expect(AgentCapability.clicks.rawValue == "clicks")
        let state = AgentState(pid: 1, level: "desktop", levelValue: 0, displays: [], process: ProcessStats(footprintBytes: 0, cpuSeconds: 0, uptimeSeconds: 0),
                               clicks: ClickState(monitoring: true, pointer: true, presses: 3, forwarded: 2, ignored: 1, lastIgnored: ClickIgnored.dock.rawValue))
        let line = ControlReply(failure: nil, state: state).encodedLine()
        let reply = try ControlReply.decode(line: line)
        #expect(reply.state.clicks == ClickState(monitoring: true, pointer: true, presses: 3, forwarded: 2, ignored: 1, lastIgnored: "dock"))
        #expect(line.contains(#""clicks":{"#) && line.contains(#""lastIgnored":"dock""#))
        // A reply of an agent without the capability has no block and no counts.
        var object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        var stateObject = try #require(object["state"] as? [String: Any])
        stateObject["clicks"] = nil
        object["state"] = stateObject
        let older = try ControlReply.decode(line: String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
        #expect(older.state.clicks == nil)
        #expect(SceneStatus(engine: "test", width: 1, height: 1, frameRate: 30, idleSeconds: 20, itemKey: "k").clickEvents == nil)
    }
}
