import AudioCore
import Foundation

/// What runs the tap in the helper (docs/02-architecture.md, "Agent: audio response",
/// "Capture"), around a `TapBackend`:
///
/// - it opens the tap while it is wanted and the permission is not denied (a denied permission
///   is reported and looked at again every 5 s, so a grant in System Settings takes effect);
/// - one fresh retry when `AudioDeviceStart` times out (status 268451843);
/// - a full rebuild (tap, aggregate device and I/O procedure) when the default output device
///   changed, 300 ms after the last change, for a running tap or one whose recovery is pending
///   (a device change never starts a stopped tap); a rebuild that fails is tried again after
///   0.5, 1 and 1.5 s, and a newer change replaces those tries;
/// - a full rebuild when the I/O procedure was not called for 3 s while the output device runs
///   (a healthy tap is called with silence too; an idle output device calls nobody), at most 3
///   such rebuilds within a minute: a fourth stall leaves the tap alone until the wanted flag
///   changes, and the state says so;
/// - a tap opened while the permission was not yet granted (the first start, when macOS shows
///   its prompt) is looked at every 2 s: once the permission reads granted it is rebuilt fully,
///   because a tap made before the grant may go on delivering silence (the only cure known for
///   a tap that delivers zeros is a full rebuild); once it reads denied the tap is released and
///   the denial is reported and looked at again every 5 s, as at a start;
/// - every failure ends in `phase` `failed` with a code and a text; nothing is thrown out of it.
@MainActor
public final class CaptureEngine {
    public enum Phase: String, Sendable {
        case idle
        case capturing
        case failed
    }

    public static let deviceQuietTime: TimeInterval = 0.3
    public static let rebuildRetries: [TimeInterval] = [0.5, 1.0, 1.5]
    public static let stallTime: TimeInterval = 3
    public static let stallWindow: TimeInterval = 60
    public static let stallRebuildLimit = 3
    public static let permissionRecheck: TimeInterval = 5
    /// How often a tap opened before the grant asks whether the permission has come.
    public static let permissionPoll: TimeInterval = 2
    /// A tap that is called but has never delivered a sample other than zero while the output
    /// device runs is rebuilt after these many seconds of it, then after each next one (the last
    /// repeats). Seen on the owner's Mac on 2026-11-29: the helper cannot read the permission
    /// (macOS keeps it for Driftglass.app), so silence is the only sign of a tap made before the
    /// grant; a rebuild costs a few milliseconds and nothing audible.
    public static let silenceRebuildSteps: [TimeInterval] = [5, 15, 60, 300]

    private let backend: any TapBackend
    private let sink: any PCMSink
    private let clock: any CaptureClock
    private let permission: () -> AudioPermission
    private let log: (String) -> Void
    /// Called whenever `phase`, the error or the counters change.
    public var onChange: (() -> Void)?

    public private(set) var phase: Phase = .idle
    public private(set) var errorCode: HelperError?
    public private(set) var error: String?
    /// The OSStatus of the last failure when Core Audio answered one, 0 otherwise (the ring's
    /// `error_code`).
    public private(set) var errorStatus: Int32 = 0
    /// Rebuilds since the helper started (device changes and stalls).
    public private(set) var rebuilds = 0
    public private(set) var stallRebuilds = 0
    /// Rebuilds of a tap that gave nothing but zeros while the output device ran.
    public private(set) var silenceRebuilds = 0
    /// True once a tap of this engine delivered a sample that is not zero: the permission is
    /// given (the only proof the helper can have).
    public private(set) var soundHeard = false
    public private(set) var format: PCMFormat?
    /// Processes the tap leaves out besides this one (the agent and its scene hosts); used at
    /// the next build of the tap.
    public var excludePids: [Int32] = []

    private var wanted = false
    private var session: (any TapSession)?
    private var deviceTimer: (any CaptureTimer)?
    private var retryTimer: (any CaptureTimer)?
    private var retryIndex = 0
    private var watchTimer: (any CaptureTimer)?
    private var permissionTimer: (any CaptureTimer)?
    private var watching = false
    private var lastCallbacks: UInt64 = 0
    private var lastCallbackChange: TimeInterval = 0
    private var stallTimes: [TimeInterval] = []
    private var stallLimitReached = false
    /// The permission as it read when the running tap was opened.
    private var openedPermission: AudioPermission = .unknown
    private var lastPermissionPoll: TimeInterval = 0
    /// Since when the running tap has been called with nothing but zeros while the output device
    /// ran; nil when it has not, or has delivered sound.
    private var silentSince: TimeInterval?
    /// The next step of `silenceRebuildSteps`; back to the first once sound is heard.
    private var silenceStep = 0

    public init(backend: any TapBackend, sink: any PCMSink, clock: any CaptureClock,
                permission: @escaping () -> AudioPermission, log: @escaping (String) -> Void = { _ in }) {
        self.backend = backend
        self.sink = sink
        self.clock = clock
        self.permission = permission
        self.log = log
    }

    public var isWanted: Bool { wanted }
    public var hasSession: Bool { session != nil }

    /// The agent's wanted flag. A change resets the stall limit.
    public func setWanted(_ wanted: Bool) {
        guard wanted != self.wanted else { return }
        self.wanted = wanted
        stallTimes = []
        stallLimitReached = false
        if wanted {
            startWatchingDevice()
            start(reason: "wanted")
        } else {
            stop()
        }
        onChange?()
    }

    // MARK: Start and stop

    private func start(reason: String) {
        guard wanted, session == nil else { return }
        permissionTimer?.cancel()
        permissionTimer = nil
        let answer = permission()
        openedPermission = answer
        if answer == .denied {
            // Said once; looked at again every 5 s without a word.
            if errorCode != .permissionDenied {
                fail(.permissionDenied, "the permission for system audio recording is denied (System Settings, Privacy & Security, "
                    + "Screen & System Audio Recording, System Audio Recording Only): nothing is captured")
            }
            permissionTimer = clock.after(Self.permissionRecheck) { [weak self] in
                guard let self, self.wanted, self.session == nil else { return }
                self.start(reason: "the permission is no longer denied")
            }
            return
        }
        do {
            try open()
            log("capture started (\(reason)): \(describe(format))")
        } catch let failure as TapError where failure.isStartTimeout {
            log("capture: \(failure); one fresh retry")
            do {
                try open()
                log("capture started on the fresh retry: \(describe(format))")
            } catch let again as TapError {
                fail(again.isStartTimeout ? .startTimeout : again.code, "\(again) (after one fresh retry of a start that timed out)",
                     status: again.status)
            } catch {
                fail(.startFailed, "\(error)")
            }
        } catch let failure as TapError {
            fail(failure.code, failure.description, status: failure.status)
        } catch {
            fail(.startFailed, "\(error)")
        }
    }

    private func open() throws {
        let made = try backend.open(sink: sink, excluding: excludePids)
        session = made
        format = made.format
        phase = .capturing
        errorCode = nil
        errorStatus = 0
        error = nil
        lastCallbacks = made.callbacks
        lastCallbackChange = clock.now
        lastPermissionPoll = clock.now
        silentSince = nil
        scheduleWatch()
        onChange?()
    }

    private func stop() {
        cancelTimers()
        stopWatchingDevice()
        if close() {
            phase = .idle
            errorCode = nil
            error = nil
        }
        format = nil
    }

    /// Releases the running tap. False when that failed (the state says so).
    @discardableResult
    private func close() -> Bool {
        guard let session else { return true }
        self.session = nil
        watchTimer?.cancel()
        watchTimer = nil
        do {
            try backend.close(session)
            return true
        } catch {
            fail(.teardownFailed, "the tap could not be released completely: \(error)")
            return false
        }
    }

    private func fail(_ code: HelperError, _ text: String, status: Int32 = 0) {
        phase = .failed
        errorCode = code
        errorStatus = status
        error = text
        log("capture failed [\(code.rawValue)]: \(text)")
        onChange?()
    }

    private func cancelTimers() {
        deviceTimer?.cancel()
        deviceTimer = nil
        retryTimer?.cancel()
        retryTimer = nil
        watchTimer?.cancel()
        watchTimer = nil
        permissionTimer?.cancel()
        permissionTimer = nil
    }

    // MARK: Device changes

    private func startWatchingDevice() {
        guard !watching else { return }
        watching = true
        backend.watchOutputDevice { [weak self] in self?.outputDeviceChanged() }
    }

    private func stopWatchingDevice() {
        guard watching else { return }
        watching = false
        backend.unwatchOutputDevice()
    }

    /// The default output device changed: one rebuild after 300 ms without a further change.
    public func outputDeviceChanged() {
        guard wanted else { return }
        deviceTimer?.cancel()
        deviceTimer = clock.after(Self.deviceQuietTime) { [weak self] in
            guard let self else { return }
            self.deviceTimer = nil
            // Only a running tap or one whose recovery is pending; never a stopped one, never
            // one that waits for the permission.
            guard self.wanted, self.session != nil || self.retryTimer != nil else { return }
            self.rebuild(reason: "the default output device changed")
        }
    }

    // MARK: Rebuild

    /// A full rebuild: everything released, everything made again. A newer rebuild replaces the
    /// tries that are still pending.
    private func rebuild(reason: String) {
        retryTimer?.cancel()
        retryTimer = nil
        retryIndex = 0
        rebuilds += 1
        log("capture: rebuilding the tap (\(reason))")
        attemptRebuild(reason: reason)
    }

    private func attemptRebuild(reason: String) {
        guard wanted else { return }
        guard close() else { return }
        do {
            try open()
            log("capture: rebuilt (\(reason)): \(describe(format))")
        } catch {
            let text = (error as? TapError)?.description ?? "\(error)"
            if retryIndex < Self.rebuildRetries.count {
                let delay = Self.rebuildRetries[retryIndex]
                retryIndex += 1
                phase = .failed
                errorCode = .rebuildFailed
                errorStatus = (error as? TapError)?.status ?? 0
                self.error = "the tap could not be rebuilt (\(text)); trying again in \(delay) s"
                log("capture: \(self.error ?? "")")
                onChange?()
                retryTimer = clock.after(delay) { [weak self] in
                    guard let self else { return }
                    self.retryTimer = nil
                    self.attemptRebuild(reason: reason)
                }
            } else {
                fail(.rebuildFailed, "the tap could not be rebuilt after \(Self.rebuildRetries.count) more tries (\(text)); "
                    + "it starts again when the wallpapers ask for sound again")
            }
        }
    }

    // MARK: Stalls

    private func scheduleWatch() {
        watchTimer?.cancel()
        watchTimer = clock.after(1) { [weak self] in self?.watch() }
    }

    /// Once a second while a tap runs: was it called?
    private func watch() {
        watchTimer = nil
        guard wanted, let session else { return }
        let now = clock.now
        // A tap opened before the grant: has the owner answered the prompt?
        if openedPermission != .granted, now - lastPermissionPoll >= Self.permissionPoll {
            lastPermissionPoll = now
            switch permission() {
            case .granted:
                openedPermission = .granted
                rebuild(reason: "the permission for system audio recording was given while the tap ran; "
                    + "a tap made before the grant may deliver silence")
                return
            case .denied:
                log("capture: the permission for system audio recording was refused while the tap ran; it is released")
                if close() { phase = .idle }
                start(reason: "the permission was refused")
                return
            case .notDetermined, .unknown:
                break
            }
        }
        let count = session.callbacks
        if count != lastCallbacks {
            lastCallbacks = count
            lastCallbackChange = now
            // Called: with sound, or with nothing but zeros?
            if session.heardSound {
                if !soundHeard {
                    soundHeard = true
                    log("capture: the tap delivers sound (the permission is given)")
                    onChange?()
                }
                silentSince = nil
                silenceStep = 0
            } else if backend.outputDeviceIsRunning() {
                let since = silentSince ?? now
                silentSince = since
                let step = Self.silenceRebuildSteps[min(silenceStep, Self.silenceRebuildSteps.count - 1)]
                if now - since >= step {
                    silenceStep += 1
                    silenceRebuilds += 1
                    rebuild(reason: "the tap gave nothing but zeros for \(Int(now - since)) s while the output device runs "
                        + "(a tap made before the permission was given stays silent; a full rebuild is the cure)")
                    return
                }
            } else {
                silentSince = nil
            }
        } else if !backend.outputDeviceIsRunning() {
            // No call is expected while the output device is idle.
            lastCallbackChange = now
        } else if now - lastCallbackChange >= Self.stallTime {
            stallTimes = stallTimes.filter { now - $0 < Self.stallWindow }
            if stallTimes.count < Self.stallRebuildLimit {
                stallTimes.append(now)
                stallRebuilds += 1
                rebuild(reason: "the tap was not called for \(Int(now - lastCallbackChange)) s while the output device runs")
                return
            }
            if !stallLimitReached {
                stallLimitReached = true
                errorCode = .stallLimit
                error = "the tap stalled again after \(Self.stallRebuildLimit) rebuilds within a minute: it is left alone until "
                    + "the wallpapers stop and start asking for sound"
                log("capture: \(error ?? "")")
                onChange?()
            }
        }
        scheduleWatch()
    }

    private func describe(_ format: PCMFormat?) -> String {
        guard let format else { return "no format" }
        return "\(Int(format.sampleRate)) Hz, " + (format.isStereo ? "stereo" : "mono (no usable stereo tap)")
    }
}
