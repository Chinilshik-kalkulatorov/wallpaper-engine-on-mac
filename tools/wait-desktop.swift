// Blocks until a desktop Space is showing on screen (the Finder desktop-icon window is in the
// on-screen window list), or until the timeout. Exit 0 = desktop showing, 2 = timeout.
//
// The owner usually works in a full-screen Space, where a desktop-level wallpaper window is not
// composited at all. Tests that need a visible desktop wait with this tool instead of switching
// Spaces for him. It only reads the window list; it needs no permission.
//
//   tools/with-build-lock.sh swiftc -O tools/wait-desktop.swift -o <scratch dir>/wait-desktop
//   <scratch dir>/wait-desktop [timeout seconds, default 2700]
import CoreGraphics
import Foundation

let timeout = Double(CommandLine.arguments.dropFirst().first ?? "2700") ?? 2700
let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
let start = Date()
func desktopShowing() -> Bool {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
    for w in list {
        guard let owner = w[kCGWindowOwnerName as String] as? String, owner == "Finder",
              let layer = w[kCGWindowLayer as String] as? Int, layer == iconLevel else { continue }
        return true
    }
    return false
}
while Date().timeIntervalSince(start) < timeout {
    if desktopShowing() { print("desktop showing after \(Int(Date().timeIntervalSince(start))) s"); exit(0) }
    usleep(200_000)
}
print("timeout after \(Int(timeout)) s")
exit(2)
