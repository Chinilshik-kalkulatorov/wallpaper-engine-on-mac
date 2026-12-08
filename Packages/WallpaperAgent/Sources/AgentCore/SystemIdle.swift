import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt

// What the screensaver reads from the system, read only and without any permission
// (docs/02-architecture.md, "Increment 7 contract"): the time since the last input (IOKit's
// `HIDIdleTime` of `IOHIDSystem`, a property of the registry, the value `ioreg -c IOHIDSystem`
// prints) and the display-sleep assertions of other processes (`IOPMCopyAssertionsByProcess`, what
// `pmset -g assertions` prints). No event tap, no global key monitor, no input device is opened.
// Each reader is behind a protocol, so the tests (and the test hooks `DRIFTGLASS_TEST_IDLE`,
// `DRIFTGLASS_TEST_MEDIA`) drive them.

/// A clock that only moves forward and counts during sleep (CLOCK_MONOTONIC), in seconds.
public enum MonotonicClock {
    public static func seconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }
}

/// Seconds since the last input of any kind (keys, mouse, trackpad).
public protocol IdleTimeSource: AnyObject {
    /// Nil when the system does not answer.
    func idleSeconds() -> Double?
    /// `system` or `test-hook`, for the status.
    var sourceName: String { get }
}

/// IOKit's `HIDIdleTime` (nanoseconds) of the `IOHIDSystem` service. The service is looked up once
/// and kept; every reading is one property of the registry.
public final class SystemIdleTime: IdleTimeSource {
    private var service: io_service_t = 0

    public init() {}

    deinit {
        if service != 0 { IOObjectRelease(service) }
    }

    public var sourceName: String { "system" }

    public func idleSeconds() -> Double? {
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        }
        guard service != 0,
              let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        else { return nil }
        return Self.seconds(fromRegistryValue: value)
    }

    /// The property is a number of nanoseconds; older systems wrote it as 8 bytes of data.
    public static func seconds(fromRegistryValue value: Any) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue / 1_000_000_000 }
        if let data = value as? Data, data.count >= 8 {
            var nanoseconds: UInt64 = 0
            withUnsafeMutableBytes(of: &nanoseconds) { _ = data.copyBytes(to: $0.bindMemory(to: UInt8.self), count: 8) }
            return Double(nanoseconds) / 1_000_000_000
        }
        return nil
    }
}

/// The test hook `DRIFTGLASS_TEST_IDLE=<seconds>` and the request `test-hook` `idle`: an idle time
/// that grows with the clock, as the real one does, and is set by the test (0 is an input now).
public final class FakeIdleTime: IdleTimeSource {
    private var lastInput: Double
    private let clock: () -> Double

    /// `seconds`: the idle time now.
    public init(seconds: Double, clock: @escaping () -> Double = MonotonicClock.seconds) {
        self.clock = clock
        lastInput = clock() - max(0, seconds)
    }

    public var sourceName: String { "test-hook" }

    public func idleSeconds() -> Double? { max(0, clock() - lastInput) }

    /// The idle time is `seconds` from now on.
    public func set(seconds: Double) {
        lastInput = clock() - max(0, seconds)
    }

    public static let variable = "DRIFTGLASS_TEST_IDLE"

    /// The value of `DRIFTGLASS_TEST_IDLE`: a number of seconds from 0 to one day. Nil otherwise.
    public static func parse(_ text: String) -> Double? {
        guard let seconds = Double(text.trimmingCharacters(in: .whitespaces)), seconds.isFinite, seconds >= 0, seconds <= 86_400 else {
            return nil
        }
        return seconds
    }
}

/// The last resort of the screensaver (the coordinator's addition, 2026-11-29). The screensaver
/// covers every display and ends at the first input, read on the agent's main thread. Should that
/// thread ever hang, the owner's screen would stay covered and every click and key would go to the
/// agent. So a thread of its own reads the idle time while the screensaver shows, and when an input
/// came more than `limit` seconds ago and the screensaver still shows, the agent ends: its windows go
/// with the process, and launchd starts it again (the restart rule), which comes back without the
/// screensaver. This is the decision; `ScreensaverWatchdog` in the agent runs it.
public struct ScreensaverWatchdogLogic: Equatable, Sendable {
    /// Seconds an input may wait for the main thread to end the screensaver.
    public static let limit: Double = 3
    /// An input this soon after the start does not count (the click that asked for it).
    public static let startGrace: Double = 0.5

    public let startedAt: Double
    /// When the first input after the start happened (monotonic seconds).
    public private(set) var inputAt: Double?

    public init(startedAt: Double) {
        self.startedAt = startedAt
    }

    /// One reading of the idle time at `now`. True when the process must end.
    public mutating func step(now: Double, idle: Double) -> Bool {
        let lastInput = now - max(0, idle)
        if inputAt == nil, lastInput > startedAt + Self.startGrace {
            inputAt = lastInput
        }
        guard let inputAt else { return false }
        return now - inputAt >= Self.limit
    }
}

/// One process that holds an assertion that keeps the display awake.
public struct DisplaySleepHolder: Equatable, Sendable {
    public var pid: Int32
    /// The process name (`proc_name`), or the pid when it cannot be read.
    public var process: String
    /// The assertion's own name (`AssertName`).
    public var name: String
    public var type: String

    public init(pid: Int32, process: String, name: String, type: String) {
        self.pid = pid
        self.process = process
        self.name = name
        self.type = type
    }
}

/// The display-sleep assertions of other processes.
public protocol DisplaySleepAssertions: AnyObject {
    /// The holders, leaving out every process in `excluding` (the agent itself and its helpers)
    /// and assertions made on behalf of one of them.
    func holders(excluding pids: Set<Int32>) -> [DisplaySleepHolder]
    var sourceName: String { get }
}

/// `IOPMCopyAssertionsByProcess`, read only.
public final class SystemDisplaySleepAssertions: DisplaySleepAssertions {
    public init() {}

    public var sourceName: String { "system" }

    public func holders(excluding pids: Set<Int32>) -> [DisplaySleepHolder] {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess, let dictionary = raw?.takeRetainedValue() as? [AnyHashable: Any] else {
            return []
        }
        var byProcess: [Int32: [[String: Any]]] = [:]
        for (key, value) in dictionary {
            guard let pid = (key as? NSNumber)?.int32Value, let list = value as? [[String: Any]] else { continue }
            byProcess[pid] = list
        }
        return Self.displaySleepHolders(byProcess, excluding: pids, processName: Self.processName(of:))
    }

    /// The assertion types that keep the display awake.
    public static let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]

    /// The holders in what `IOPMCopyAssertionsByProcess` returned: assertions of a display type
    /// whose level is on (255, or no level given), of processes that are not left out and not made
    /// on behalf of one that is. Sorted by pid.
    public static func displaySleepHolders(_ byProcess: [Int32: [[String: Any]]], excluding pids: Set<Int32>,
                                           processName: (Int32) -> String) -> [DisplaySleepHolder] {
        var found: [DisplaySleepHolder] = []
        for (pid, assertions) in byProcess.sorted(by: { $0.key < $1.key }) where !pids.contains(pid) {
            for assertion in assertions {
                guard let type = assertion["AssertType"] as? String, displayTypes.contains(type) else { continue }
                if let level = (assertion["AssertLevel"] as? NSNumber)?.intValue, level != 255 { continue }
                if let behalf = (assertion["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value, pids.contains(behalf) { continue }
                found.append(DisplaySleepHolder(pid: pid, process: processName(pid), name: (assertion["AssertName"] as? String) ?? "", type: type))
            }
        }
        return found
    }

    public static func processName(of pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return "pid \(pid)" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// The test hook `DRIFTGLASS_TEST_MEDIA` and the request `test-hook` `media`: no assertion
/// (`none`), or one held by a process that stands for a video player (`held`, or `held:<name>`).
public final class FakeDisplaySleepAssertions: DisplaySleepAssertions {
    public var held: String?

    public init(held: String?) {
        self.held = held
    }

    public var sourceName: String { "test-hook" }

    public func holders(excluding pids: Set<Int32>) -> [DisplaySleepHolder] {
        guard let held else { return [] }
        return [DisplaySleepHolder(pid: 0, process: held, name: "test hook", type: "PreventUserIdleDisplaySleep")]
    }

    public static let variable = "DRIFTGLASS_TEST_MEDIA"

    /// `none` gives nil inside `.some`; `held` and `held:<name>` give the name; anything else nil.
    public static func parse(_ text: String) -> String?? {
        let value = text.trimmingCharacters(in: .whitespaces)
        if value == "none" { return .some(nil) }
        if value == "held" { return .some("test-player") }
        if value.hasPrefix("held:"), value.count > 5 { return .some(String(value.dropFirst(5))) }
        return nil
    }
}
