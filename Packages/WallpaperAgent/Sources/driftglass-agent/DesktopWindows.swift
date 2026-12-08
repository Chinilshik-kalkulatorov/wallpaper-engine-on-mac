import AgentCore
import AppKit

/// What the window server says about the screen, for the decision whether a click was on the
/// desktop (`DesktopClicks.decide`). It only reads: the list of windows on screen with the fields
/// that need no permission (number, owner, level, bounds; no titles, and nothing is captured), and
/// which window a mouse-down at a place would go to.
@MainActor
enum DesktopWindows {
    /// The windows on screen, front to back.
    static func onScreen() -> [ScreenWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var owners: [Int: String] = [:]
        return list.compactMap { entry -> ScreenWindow? in
            guard let number = entry[kCGWindowNumber as String] as? Int,
                  let boundsValue = entry[kCGWindowBounds as String],
                  let bounds = CGRect(dictionaryRepresentation: boundsValue as! CFDictionary) else { return nil }
            let pid = entry[kCGWindowOwnerPID as String] as? Int ?? 0
            let owner: String
            if let known = owners[pid] {
                owner = known
            } else {
                // The bundle identifier, which no localisation changes; the process name for a
                // process that has none (the window server).
                owner = NSRunningApplication(processIdentifier: pid_t(pid))?.bundleIdentifier
                    ?? (entry[kCGWindowOwnerName as String] as? String ?? "")
                owners[pid] = owner
            }
            return ScreenWindow(number: number, owner: owner, layer: entry[kCGWindowLayer as String] as? Int ?? 0,
                                bounds: bounds, alpha: entry[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The window a mouse-down at this place (AppKit screen coordinates) would go to, by the
    /// window server's own hit-testing: windows that ignore mouse events, like the wallpaper
    /// window, and transparent places are passed over. Nil when there is none.
    static func hit(atScreenLocation location: NSPoint) -> Int? {
        let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
        return number > 0 ? number : nil
    }

    static var levels: DesktopClicks.Levels {
        DesktopClicks.Levels(desktopIcon: Int(CGWindowLevelForKey(.desktopIconWindow)), dock: Int(CGWindowLevelForKey(.dockWindow)),
                             mainMenu: Int(CGWindowLevelForKey(.mainMenuWindow)))
    }

    /// The height of the main display in points: what turns AppKit's screen coordinates into
    /// the window server's (`DesktopClicks.flipped`).
    static var mainDisplayHeight: CGFloat {
        CGDisplayBounds(CGMainDisplayID()).height
    }
}
