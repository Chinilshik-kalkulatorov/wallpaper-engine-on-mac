import AppKit
import Foundation
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// A measurement, not a check: what WebKit does with a web wallpaper in a real desktop-level
/// window, visible or not. It puts a window of the agent's kind on the desktop (behind every
/// application, never key, click-through), so it is switched off unless asked for:
///
///     DRIFTGLASS_LIVE_WINDOW=1 tools/swift-test.sh Packages/WallpaperAgent --filter LiveWindow
///
/// `DRIFTGLASS_LIVE_SECONDS` sets the length of each phase (default 6). The figures are printed as
/// lines that start with `MEASURE`; NOTES.md records the runs that were made.
@Suite("Live window measurements", .serialized, .showsWindows,
       .enabled(if: ProcessInfo.processInfo.environment["DRIFTGLASS_LIVE_WINDOW"] == "1",
                "set DRIFTGLASS_LIVE_WINDOW=1 to put a desktop-level window on screen and measure"))
@MainActor
struct LiveWindowTests {
    private final class WallpaperLikeWindow: NSWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private struct Sample {
        var raf = 0
        var frames = 0
        var timers = 0
        var visibility = "?"
        var cpu: [String: Double] = [:]
        var footprint: [String: UInt64] = [:]
        var at = Date()
    }

    private func sample(_ renderer: WebRenderer) async -> Sample {
        var result = Sample()
        if let text = await renderer.evaluateForTesting("JSON.stringify([driftglassTest.raf, driftglassTest.frames, driftglassTest.timers, document.visibilityState])"),
           let values = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any], values.count == 4 {
            result.raf = values[0] as? Int ?? 0
            result.frames = values[1] as? Int ?? 0
            result.timers = values[2] as? Int ?? 0
            result.visibility = values[3] as? String ?? "?"
        }
        for process in WebKitProcesses.current() {
            result.cpu[process.role, default: 0] += process.cpuSeconds
            result.footprint[process.role, default: 0] += process.footprintBytes
        }
        result.at = Date()
        return result
    }

    private func phase(_ name: String, _ renderer: WebRenderer, window: NSWindow, seconds: Double) async {
        let before = await sample(renderer)
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        let after = await sample(renderer)
        let span = after.at.timeIntervalSince(before.at)
        func rate(_ a: Int, _ b: Int) -> String { String(format: "%.1f", Double(b - a) / span) }
        let cpu = ["web-content", "gpu", "networking"].map { role in
            String(format: "%@ %.1f%%", role, ((after.cpu[role] ?? 0) - (before.cpu[role] ?? 0)) / span * 100)
        }.joined(separator: ", ")
        let memory = ["web-content", "gpu", "networking"].map { role in
            String(format: "%@ %.0f MB", role, Double(after.footprint[role] ?? 0) / 1_048_576)
        }.joined(separator: ", ")
        print("MEASURE \(name): window visible to the window server: \(window.occlusionState.contains(.visible)); document \(after.visibility); "
            + "animation callbacks \(rate(before.raf, after.raf))/s, frames drawn \(rate(before.frames, after.frames))/s, "
            + "100 ms timer \(rate(before.timers, after.timers))/s; cpu of one core: \(cpu); footprint: \(memory); over \(String(format: "%.1f", span)) s")
    }

    @Test func whatWebKitDoesInADesktopLevelWindow() async throws {
        let seconds = Double(ProcessInfo.processInfo.environment["DRIFTGLASS_LIVE_SECONDS"] ?? "") ?? 6
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let screen = try #require(NSScreen.main)
        let frame = screen.frame
        let window = WallpaperLikeWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.animationBehavior = .none
        window.title = "Driftglass measurement window"
        let host = NSView(frame: NSRect(origin: .zero, size: frame.size))
        host.wantsLayer = true
        window.contentView = host
        window.setFrame(frame, display: false)

        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let folder = try #require(item.folder)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload,
                                                      identity: WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url),
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = frame.size
        configuration.properties = PropertySet(item: item).payload()
        let renderer = WebRenderer(configuration: configuration)
        guard case .view(let view) = renderer.presentation else {
            Issue.record("a web renderer presents a view")
            return
        }
        view.frame = host.bounds
        host.addSubview(view)
        window.orderFrontRegardless()
        defer {
            renderer.teardown()
            window.orderOut(nil)
            window.close()
        }
        _ = try await renderer.prepare()
        print("MEASURE window \(window.windowNumber), \(Int(frame.width))x\(Int(frame.height)) pt at backing scale \(screen.backingScaleFactor), level \(window.level.rawValue)")

        renderer.resume()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await phase("playing", renderer, window: window, seconds: seconds)
        renderer.pause(keepPicture: true)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await phase("paused by the agent", renderer, window: window, seconds: seconds)
        let held = renderer.status.web?.paused ?? false
        #expect(held)
        renderer.resume()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await phase("playing again", renderer, window: window, seconds: seconds)
    }
}
