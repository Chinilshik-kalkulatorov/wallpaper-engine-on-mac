import Darwin
import Foundation
import IOKit

/// Pictures that wait for what they should show (increment 9 review).
///
/// What a window shows follows a change (a click, a volume, a property) after a time that depends
/// on the load of the machine: a picture taken after a fixed pause of 300 or 600 ms was sometimes
/// one frame early under a full run while the owner used the Mac, and the same test passed alone.
/// So a test takes pictures until the one it waits for appears or `timeout` passes, and checks
/// the last one as before. A picture that never shows it still fails the test; the wait only
/// removes the dependence on how quickly this machine got there.
///
/// `take` makes one picture (each suite has its own way, for example waiting for frames to flow
/// again after a capture of a scene); `wanted` says whether it shows what the test waits for.
func pictureUntil<Picture>(timeout: TimeInterval = 6, every pause: TimeInterval = 0.2,
                           _ take: () async throws -> Picture, _ wanted: (Picture) -> Bool) async throws -> Picture {
    let began = Date()
    let deadline = began.addingTimeInterval(timeout)
    var picture = try await take()
    var tries = 1
    while !wanted(picture), Date() < deadline {
        try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
        picture = try await take()
        tries += 1
    }
    let waited = Date().timeIntervalSince(began)
    if !wanted(picture) {
        print("MEASURE picture: not what the test waits for after \(tries) picture(s) in \(String(format: "%.1f", waited)) s; \(MachineLoad.summary())")
    } else if tries > 1 {
        print("MEASURE picture: what the test waits for in picture \(tries), after \(String(format: "%.1f", waited)) s")
    }
    return picture
}

/// What the machine was doing, for the message of a test that depends on time: the load average
/// and how long ago the owner last touched the keyboard or the mouse (`HIDIdleTime`, the same
/// figure `ioreg -c IOHIDSystem` prints; read from the registry, no input device is opened). It
/// tells owner activity and machine load apart from a defect.
enum MachineLoad {
    static func summary() -> String {
        var loads = [Double](repeating: 0, count: 3)
        let count = getloadavg(&loads, 3)
        let load = count == 3 ? loads.map { String(format: "%.2f", $0) }.joined(separator: " ") : "?"
        let idle = hidIdleSeconds().map { String(format: "%.0f s", $0) } ?? "?"
        return "load average \(load), owner idle \(idle)"
    }

    /// Seconds since the last keyboard or mouse event of anybody on this Mac, or nil.
    static func hidIdleSeconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber else { return nil }
        return value.doubleValue / 1_000_000_000
    }
}
