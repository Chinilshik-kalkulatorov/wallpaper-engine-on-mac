import AgentCore
import Foundation
import IOKit.ps

/// Where the power comes from and whether Low Power Mode is on, read from the system: IOKit's
/// power sources (`IOPSGetProvidingPowerSourceType`) and `ProcessInfo.isLowPowerModeEnabled`.
/// Calls `onChange` on the main thread when either changes. Neither needs a permission.
///
/// With the test hook `DRIFTGLASS_TEST_POWER` the system is not asked at all: the state is the
/// hook's, and `fake(_:)` changes it.
@MainActor
final class PowerMonitor {
    private(set) var state: PowerState
    private let faked: Bool
    private var runLoopSource: CFRunLoopSource?
    private var observer: NSObjectProtocol?
    var onChange: ((PowerState) -> Void)?

    init(testValue: PowerState?) {
        faked = testValue != nil
        state = testValue ?? Self.read()
    }

    var isFaked: Bool { faked }

    /// Starts listening. Nothing to do for a faked state.
    func start() {
        guard !faked, runLoopSource == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(powerSourcesChanged, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        observer = NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode) }
        runLoopSource = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Reads the system again; tells `onChange` when the state differs.
    func refresh() {
        guard !faked else { return }
        set(Self.read())
    }

    /// Test hook: the state as given.
    func fake(_ new: PowerState) {
        guard faked else { return }
        set(new)
    }

    private func set(_ new: PowerState) {
        guard new != state else { return }
        state = new
        onChange?(new)
    }

    /// The providing power source ("Battery Power", "AC Power", "UPS Power") and Low Power Mode.
    /// A Mac without a battery is never on battery.
    static func read() -> PowerState {
        var onBattery = false
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
            onBattery = type == kIOPMBatteryPowerKey
        }
        return PowerState(onBattery: onBattery, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

/// IOKit calls this on the main run loop when a power source changes.
private func powerSourcesChanged(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated { monitor.refresh() }
}
