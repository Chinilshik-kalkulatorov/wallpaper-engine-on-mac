import AudioCore
import CoreAudio
import Foundation

/// A failed step of building or releasing the tap, with the status Core Audio answered.
public struct TapError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `AudioDeviceStart` answered `MACH_RCV_TIMED_OUT`: the audio service did not reply in time
    /// (the I/O may have started without an acknowledgement).
    public static let startTimeoutStatus: OSStatus = 268_451_843

    public let code: HelperError
    public let step: String
    public let status: OSStatus

    public init(_ code: HelperError, step: String, status: OSStatus) {
        self.code = code
        self.step = step
        self.status = status
    }

    public var isStartTimeout: Bool { status == Self.startTimeoutStatus }

    public var description: String {
        "\(step) failed with status \(status)\(Self.fourCharacters(status).map { " ('\($0)')" } ?? "")"
            + (isStartTimeout ? " (MACH_RCV_TIMED_OUT: the audio service did not answer in time)" : "")
    }

    static func fourCharacters(_ status: OSStatus) -> String? {
        let value = UInt32(bitPattern: status)
        let bytes = [UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
        guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return nil }
        return String(bytes: bytes, encoding: .ascii)
    }
}

/// One running tap: what the I/O procedure is called with and how often it was called.
public protocol TapSession: AnyObject {
    var format: PCMFormat { get }
    /// Calls of the I/O procedure so far, silent ones included.
    var callbacks: UInt64 { get }
    /// True once the tap has delivered a sample that is not zero. A tap without the permission
    /// delivers zeros and no error, and the helper cannot read the permission itself (macOS keeps
    /// it for Driftglass.app, the application that contains the helper): sound is the proof.
    var heardSound: Bool { get }
}

/// The Core Audio surface of the capture (`CoreAudioTap`), behind a protocol so that
/// everything around it (start, stop, device changes, stalls, the timeout retry, failures) is
/// tested with a fake. The real one is run for the first time by the owner.
@MainActor
public protocol TapBackend: AnyObject {
    /// Builds the tap, the private aggregate device and the I/O procedure that copies into
    /// `sink`, and starts the device. On failure everything made so far is released again
    /// (stopped first when the start may have begun) and the error says which step failed.
    func open(sink: any PCMSink, excluding pids: [Int32]) throws -> any TapSession
    /// Stops and releases in reverse order: device I/O, I/O procedure, aggregate device, tap.
    /// Throws the first step that failed; what could not be released is left alone (never
    /// freed while Core Audio may still call into it).
    func close(_ session: any TapSession) throws
    /// Whether the default output device is running for any client. A failed query reads as
    /// not running, so an unreadable device never causes a rebuild.
    func outputDeviceIsRunning() -> Bool
    /// Calls `changed` whenever the default output device changes, until `unwatch`.
    func watchOutputDevice(_ changed: @escaping @MainActor () -> Void)
    func unwatchOutputDevice()
}

/// Timers of the capture, so that the tests can move time by hand.
@MainActor
public protocol CaptureClock: AnyObject {
    var now: TimeInterval { get }
    @discardableResult
    func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any CaptureTimer
}

@MainActor
public protocol CaptureTimer: AnyObject {
    func cancel()
}

/// The clock of the running helper: the main queue and the monotonic clock.
@MainActor
public final class MainQueueClock: CaptureClock {
    public init() {}

    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private final class Item: CaptureTimer {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    public func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any CaptureTimer {
        let item = Item()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds)) {
            MainActor.assumeIsolated {
                if !item.cancelled { work() }
            }
        }
        return item
    }
}
