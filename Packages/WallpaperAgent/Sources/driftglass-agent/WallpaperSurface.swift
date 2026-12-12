import AgentCore
import AppKit
import CoreImage
import QuartzCore

/// Facts about a display that AppKit does not hand out directly.
enum DisplayInfo {
    static func id(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Stable across reboots, unlike the numeric id.
    static func uuid(of display: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    /// The physical pixel size of the panel: the largest display mode flagged as native.
    /// The current mode cannot be used, because a scaled HiDPI mode reports its backing size.
    static func panelPixels(of display: CGDirectDisplayID) -> (width: Double, height: Double)? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] else { return nil }
        let nativeFlag: UInt32 = 0x0200_0000  // kDisplayModeNativeFlag, IOGraphicsTypes.h
        let native = modes.filter { $0.ioFlags & nativeFlag != 0 }
        guard let best = native.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) else {
            return nil
        }
        return (Double(best.pixelWidth), Double(best.pixelHeight))
    }

    static func isAsleep(_ display: CGDirectDisplayID) -> Bool {
        CGDisplayIsAsleep(display) != 0
    }

    /// Lock and fast-user-switching state of this login session, read from the window server.
    static func sessionState() -> (locked: Bool?, onConsole: Bool?) {
        guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any] else { return (nil, nil) }
        // The lock key is only present while the screen is locked.
        let locked = (dictionary["CGSSessionScreenIsLocked"] as? Bool) ?? false
        let onConsole = dictionary[kCGSessionOnConsoleKey as String] as? Bool
        return (locked, onConsole)
    }

    static func desktopLevels() -> (desktop: Int, desktopIcon: Int) {
        (Int(CGWindowLevelForKey(.desktopWindow)), Int(CGWindowLevelForKey(.desktopIconWindow)))
    }

    /// A screen as the agent works with it (increment 7): id, UUID, name, frame, pixels, whether
    /// it is the main and the built-in display.
    static func describe(_ screen: NSScreen, id: CGDirectDisplayID) -> DisplayDescription {
        let panel = panelPixels(of: id).map { PixelSize(width: Int($0.width), height: Int($0.height)) }
        return DisplayDescription(id: id, uuid: uuid(of: id), name: screen.localizedName, frame: DisplayFrame(screen.frame),
                                  backingScale: screen.backingScaleFactor, panelPixels: panel,
                                  main: CGDisplayIsMain(id) != 0, builtin: CGDisplayIsBuiltin(id) != 0,
                                  maximumFramesPerSecond: screen.maximumFramesPerSecond > 0 ? screen.maximumFramesPerSecond : nil)
    }
}

extension DisplayFrame {
    init(_ rect: NSRect) {
        self.init(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }

    var rect: NSRect { NSRect(x: x, y: y, width: width, height: height) }
}

/// A borderless window that never takes focus and is never moved by AppKit. The one exception is
/// the screensaver of a real agent (increment 7): while it shows, one of its windows may be the key
/// window (`acceptsKeyboard`), so that the keys the owner presses reach the agent, not the
/// application below, and are swallowed there without a sound.
///
/// 1.1.1: a panel that does not activate the agent when it is clicked. While the wallpaper covers
/// the desktop icons (the rule `hideIcons`) the window takes the clicks on the desktop; the
/// application in front stays in front and keeps its menu bar, as on a desktop without icons.
/// (The screensaver activates the agent itself.)
final class WallpaperWindow: NSPanel {
    /// True only while a real agent's screensaver shows (never in a test agent).
    var acceptsKeyboard = false

    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }

    // A key that reaches a window without a responder for it makes the system beep. The
    // screensaver's window takes every key and does nothing with it: the press itself ends the
    // screensaver through the idle time.
    override func keyDown(with event: NSEvent) {
        if !acceptsKeyboard { super.keyDown(with: event) }
    }

    override func keyUp(with event: NSEvent) {
        if !acceptsKeyboard { super.keyUp(with: event) }
    }

    override func flagsChanged(with event: NSEvent) {
        if !acceptsKeyboard { super.flagsChanged(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        acceptsKeyboard ? true : super.performKeyEquivalent(with: event)
    }

    /// AppKit would otherwise keep windows out of the menu-bar area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// The desktop-level windows of one display, or of every display of a span (increment 7), and the
/// layer tree inside them. A surface has one pane per display: a window with a view that holds
/// what renderers show. For a span the picture is laid out at the size of the bounding box in
/// every pane and each window shows its part of it (the rest lies outside the window); a renderer
/// that cannot be drawn once for all (a web page) gives each pane a presentation of its own size.
@MainActor
final class WallpaperSurface {
    /// One window per display.
    struct Pane {
        let display: CGDirectDisplayID
        let window: WallpaperWindow
        let hostView: NSView
        /// The display's frame in global points.
        var frame: NSRect
    }

    private(set) var panes: [Pane]
    /// The frame of the whole picture: the display's own frame, or the bounding box of a span.
    private(set) var box: NSRect
    /// What renderers show, back to front: each in a view of its own per pane, so that a fade
    /// can put a new one above the old one whatever kind each is (a layer, or a web view).
    private var slots: [Slot] = []
    private(set) var layerScale: Double = 1

    private struct Slot {
        /// The layer or view of the renderer.
        let identity: ObjectIdentifier
        /// The views that hold it (or a mirror of it) in each pane; nil where a pane shows nothing of it.
        let views: [NSView?]
        /// The layers in those views, where they are layers.
        let layers: [CALayer?]
    }

    /// What a pane shows of a renderer (`attach`).
    enum Piece {
        /// Laid out at the size of the whole box and cut by the pane's window.
        case box(RendererPresentation)
        /// Laid out at the pane's own size.
        case own(RendererPresentation)
        /// Nothing.
        case none
    }

    /// On every Space, not part of Mission Control or window cycling, never a full-screen window.
    static let collectionBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
    /// The screensaver of a real agent: on every Space, full-screen ones included (where the owner
    /// usually works), above the application that is full screen there.
    static let screensaverBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

    /// One display: `frame` is its frame.
    convenience init(frame: NSRect, level: Int, displayName: String, role: String = "Wallpaper", display: CGDirectDisplayID = 0) {
        self.init(panes: [(display, frame, displayName)], box: frame, level: level, role: role)
    }

    /// One window per entry of `panes`, which together make up `box`.
    init(panes descriptions: [(display: CGDirectDisplayID, frame: NSRect, name: String)], box: NSRect, level: Int, role: String = "Wallpaper") {
        self.box = box
        panes = descriptions.map { description in
            let window = WallpaperWindow(contentRect: description.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isFloatingPanel = false
            window.becomesKeyOnlyIfNeeded = false
            let hostView = NSView(frame: NSRect(origin: .zero, size: description.frame.size))
            hostView.wantsLayer = true
            hostView.layer?.backgroundColor = CGColor(gray: 0, alpha: 1)
            hostView.layer?.masksToBounds = true
            hostView.autoresizingMask = [.width, .height]

            window.title = MenuText.windowTitle(screensaver: role == "Screensaver", display: description.name)
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: level)
            window.collectionBehavior = Self.collectionBehavior
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.canHide = false
            window.hidesOnDeactivate = false
            window.isRestorable = false
            window.isExcludedFromWindowsMenu = true
            window.animationBehavior = .none
            window.isMovable = false
            window.contentView = hostView
            window.setFrame(description.frame, display: false)
            return Pane(display: description.display, window: window, hostView: hostView, frame: description.frame)
        }
    }

    /// The window of the first pane (the only one of a display of its own).
    var window: WallpaperWindow { panes[0].window }

    var windowNumber: Int? { windowNumber(pane: 0) }

    func windowNumber(pane index: Int) -> Int? {
        guard panes.indices.contains(index) else { return nil }
        let number = panes[index].window.windowNumber
        return number > 0 ? number : nil
    }

    /// The window numbers of every pane.
    var windowNumbers: [Int] { panes.indices.compactMap { windowNumber(pane: $0) } }

    func owns(_ window: NSWindow) -> Bool { panes.contains { $0.window === window } }

    var isVisible: Bool { window.isVisible }

    /// Covered only when every pane is covered: a span plays while any part of it can be seen.
    var isOccluded: Bool { panes.allSatisfy { !$0.window.occlusionState.contains(.visible) } }

    /// Shows the windows without activating the application or taking focus.
    func show() {
        for pane in panes where !pane.window.isVisible {
            pane.window.orderFrontRegardless()
        }
    }

    func hide() {
        for pane in panes { pane.window.orderOut(nil) }
    }

    /// Puts the windows in front of the others of their level, without activating anything.
    func orderFront() {
        for pane in panes { pane.window.orderFrontRegardless() }
    }

    /// The display (one pane) moved or changed its size.
    func update(frames: [NSRect], box: NSRect) {
        self.box = box
        for index in panes.indices where index < frames.count { panes[index].frame = frames[index] }
    }

    private static func identity(of presentation: RendererPresentation) -> ObjectIdentifier {
        switch presentation {
        case .layer(let layer): return ObjectIdentifier(layer)
        case .view(let view): return ObjectIdentifier(view)
        }
    }

    /// The rectangle of the whole box in a pane's view.
    private func boxFrame(in pane: Pane) -> NSRect {
        NSRect(x: box.minX - pane.frame.minX, y: box.minY - pane.frame.minY, width: box.width, height: box.height)
    }

    /// Puts what a renderer shows into the windows, above whatever is there: a layer it fills, or
    /// a view it owns. `pieces` says what each pane shows (one per pane); without it the first pane
    /// shows `presentation` at its own size, which is all there is for a display of its own.
    /// `hidden` puts it in fully transparent (a fade prepares the new wallpaper behind the old one
    /// this way; `fadeIn` shows it).
    func attach(_ presentation: RendererPresentation, pieces given: [Piece]? = nil, hidden: Bool = false) {
        detach(presentation)
        let pieces = given ?? [.own(presentation)]
        var views: [NSView?] = [], layers: [CALayer?] = []
        for (index, pane) in panes.enumerated() {
            let piece = index < pieces.count ? pieces[index] : .none
            let content: RendererPresentation
            let frame: NSRect
            // A display of its own follows its window's size; the panes of a span are laid out
            // once (a change of the displays makes a new span).
            let resizes: Bool
            switch piece {
            case .none:
                views.append(nil)
                layers.append(nil)
                continue
            case .box(let presentation):
                content = presentation
                frame = boxFrame(in: pane)
                resizes = panes.count == 1
            case .own(let presentation):
                content = presentation
                frame = pane.hostView.bounds
                resizes = true
            }
            let view = NSView(frame: frame)
            view.wantsLayer = true
            if resizes { view.autoresizingMask = [.width, .height] }
            switch content {
            case .layer(let layer):
                // A view that hosts the renderer's layer: the layer is the only thing in it.
                let root = CALayer()
                root.backgroundColor = .clear
                root.frame = view.bounds
                view.layer = root
                view.wantsLayer = true
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.frame = root.bounds
                layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                layer.contentsScale = layerScale
                root.addSublayer(layer)
                CATransaction.commit()
                layers.append(layer)
            case .view(let inner):
                // A view (a web view) draws at the window's own backing scale; the layer scale cap
                // does not reach it.
                inner.frame = view.bounds
                inner.autoresizingMask = [.width, .height]
                view.addSubview(inner)
                layers.append(nil)
            }
            view.alphaValue = hidden ? 0 : 1
            pane.hostView.addSubview(view, positioned: .above, relativeTo: nil)
            views.append(view)
        }
        slots.append(Slot(identity: Self.identity(of: presentation), views: views, layers: layers))
    }

    /// Puts Core Image filters over a presentation (the colour settings and the image filter of
    /// Wallpaper Engine for what the agent draws itself), or takes them away, in every pane. The
    /// view renders its layers in this process with Core Image (`layerUsesCoreImageFilters`) only
    /// while it has a filter: without one it renders as it always did, at no cost.
    func setFilters(_ filters: [CIFilter], for presentation: RendererPresentation) {
        let identity = Self.identity(of: presentation)
        guard let slot = slots.first(where: { $0.identity == identity }) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in slot.views.compactMap({ $0 }) {
            if filters.isEmpty {
                if !(view.contentFilters.isEmpty) { view.contentFilters = [] }
                if view.layerUsesCoreImageFilters { view.layerUsesCoreImageFilters = false }
            } else {
                view.layerUsesCoreImageFilters = true
                view.contentFilters = filters
            }
        }
        CATransaction.commit()
    }

    /// True while the view of a presentation has filters (for the status and the tests).
    func filterCount(of presentation: RendererPresentation) -> Int {
        let identity = Self.identity(of: presentation)
        return slots.first(where: { $0.identity == identity })?.views.compactMap { $0 }.first?.contentFilters.count ?? 0
    }

    /// Fades a presentation that was attached `hidden` in over `seconds`, in every pane.
    func fadeIn(_ presentation: RendererPresentation, seconds: TimeInterval) {
        let identity = Self.identity(of: presentation)
        guard let slot = slots.first(where: { $0.identity == identity }) else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for view in slot.views.compactMap({ $0 }) { view.animator().alphaValue = 1 }
        }
    }

    /// Ends a fade-in at once: the presentation is fully shown (a new fade begins while the last
    /// one still runs).
    func finishFade(_ presentation: RendererPresentation) {
        let identity = Self.identity(of: presentation)
        guard let slot = slots.first(where: { $0.identity == identity }) else { return }
        for view in slot.views.compactMap({ $0 }) where view.alphaValue < 1 || view.layer?.animationKeys()?.isEmpty == false {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.layer?.removeAllAnimations()
            view.alphaValue = 1
            CATransaction.commit()
        }
    }

    /// Takes one presentation out of the windows.
    func detach(_ presentation: RendererPresentation) {
        let identity = Self.identity(of: presentation)
        guard let index = slots.firstIndex(where: { $0.identity == identity }) else { return }
        remove(slots.remove(at: index))
    }

    /// Takes everything out of the windows.
    func detach() {
        for slot in slots { remove(slot) }
        slots = []
    }

    private func remove(_ slot: Slot) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in slot.layers.compactMap({ $0 }) { layer.removeFromSuperlayer() }
        for view in slot.views.compactMap({ $0 }) {
            for inner in view.subviews { inner.removeFromSuperview() }
            view.removeFromSuperview()
        }
        CATransaction.commit()
    }

    /// Puts level, behaviour, frames and layer scale back to what they must be. Returns what had
    /// to be corrected, for the log. `behavior` and `ignoresMouse` are the wallpaper's (the
    /// defaults), or those of a real agent's screensaver while it shows.
    func reassert(level: Int, layerScale: Double, shouldBeVisible: Bool,
                  behavior: NSWindow.CollectionBehavior = WallpaperSurface.collectionBehavior, ignoresMouse: Bool = true) -> [String] {
        var corrections: [String] = []
        for pane in panes {
            let window = pane.window
            let prefix = panes.count > 1 ? "display \(pane.display): " : ""
            if window.level.rawValue != level {
                corrections.append(prefix + "level \(window.level.rawValue) -> \(level)")
                window.level = NSWindow.Level(rawValue: level)
            }
            if window.collectionBehavior != behavior {
                corrections.append(prefix + "collection behaviour")
                window.collectionBehavior = behavior
            }
            if window.frame != pane.frame {
                corrections.append(prefix + "frame \(Self.describe(window.frame)) -> \(Self.describe(pane.frame))")
                window.setFrame(pane.frame, display: true)
            }
            if window.ignoresMouseEvents != ignoresMouse {
                corrections.append(prefix + (ignoresMouse ? "click-through" : "takes clicks"))
                window.ignoresMouseEvents = ignoresMouse
            }
        }
        if self.layerScale != layerScale {
            if slots.contains(where: { $0.layers.contains { $0 != nil } }) { corrections.append("layer scale \(self.layerScale) -> \(layerScale)") }
            self.layerScale = layerScale
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for slot in slots {
                for layer in slot.layers.compactMap({ $0 }) { layer.contentsScale = layerScale }
            }
            CATransaction.commit()
        }
        if shouldBeVisible {
            for pane in panes where !pane.window.isVisible {
                corrections.append((panes.count > 1 ? "display \(pane.display): " : "") + "ordered front again")
                pane.window.orderFrontRegardless()
            }
        }
        return corrections
    }

    /// The windows are closed for good. They are freed when the event loop's pool is emptied:
    /// whoever closes them for good calls `AgentController.letClosedWindowsGo()` afterwards.
    func close() {
        detach()
        for pane in panes {
            pane.window.orderOut(nil)
            pane.window.close()
        }
    }

    private static func describe(_ rect: NSRect) -> String {
        "\(Int(rect.origin.x)),\(Int(rect.origin.y)) \(Int(rect.width))x\(Int(rect.height))"
    }
}
