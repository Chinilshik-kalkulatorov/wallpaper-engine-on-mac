import CWallpaperMachine
import Foundation
import IOSurface
import SceneHostProtocol
import SceneHostWMSupport

/// What the engine's threads tell the control queue: the load report, the first frame, a render
/// failure, the answer to a property document, and the log. One instance for the process, because
/// the engine's hooks are process-wide.
final class EngineSignals: @unchecked Sendable {
    struct LoadReport {
        var refused: Bool
        var reason: String
        var counts: EngineLoadCounts
    }

    struct PreviewAnswer {
        var applied: Bool
        var deferred: [String]
    }

    private let condition = NSCondition()
    private var report: LoadReport?
    private var firstFrame = false
    private var renderFailed = false
    private var previews: [PreviewAnswer] = []
    private var capturing = false
    private var captured: [EngineLogLine] = []
    /// The engine's mark that the scene reads the audio spectrum, and whether the client was told.
    private var audioAsked = false
    private var audioTold = false

    // MARK: Written by the engine's threads

    func noteLoadReport(_ new: LoadReport) {
        condition.lock()
        report = new
        condition.broadcast()
        condition.unlock()
    }

    func noteFirstFrame() {
        condition.lock()
        firstFrame = true
        condition.broadcast()
        condition.unlock()
    }

    func noteRenderFailure() {
        condition.lock()
        renderFailed = true
        condition.broadcast()
        condition.unlock()
    }

    func notePreview(_ answer: PreviewAnswer) {
        condition.lock()
        previews.append(answer)
        condition.broadcast()
        condition.unlock()
    }

    func noteAudioRequirement(_ required: Bool) {
        condition.lock()
        if required { audioAsked = true }
        condition.unlock()
    }

    /// True once per load, from the moment the engine has said that the scene reads the audio
    /// spectrum: whoever gets the answer tells the client (the load report, or a log line when
    /// the mark comes after it).
    func takeAudioRequirement() -> Bool {
        condition.lock(); defer { condition.unlock() }
        guard audioAsked, !audioTold else { return false }
        audioTold = true
        return true
    }

    /// Whether the scene of the current load has marked itself as reading the audio spectrum
    /// (`stats.readsAudio`). The engine's mark is monotonic for a scene; a new load starts at false.
    var readsAudio: Bool {
        condition.lock(); defer { condition.unlock() }
        return audioAsked
    }

    /// Kept for the report of the load in progress, when there is one.
    func noteLog(_ line: EngineLogLine) {
        condition.lock()
        if capturing, captured.count < 4000 { captured.append(line) }
        condition.unlock()
    }

    // MARK: Read by the control queue

    /// Forgets the previous load and starts collecting the log of the next one.
    func beginLoad() {
        condition.lock()
        report = nil
        firstFrame = false
        renderFailed = false
        previews = []
        capturing = true
        captured = []
        audioAsked = false
        audioTold = false
        condition.unlock()
    }

    /// Stops collecting and hands the collected log lines over.
    func endLoad() -> [EngineLogLine] {
        condition.lock(); defer { condition.unlock() }
        capturing = false
        let lines = captured
        captured = []
        return lines
    }

    var renderFailureSeen: Bool {
        condition.lock(); defer { condition.unlock() }
        return renderFailed
    }

    enum LoadOutcome {
        /// The scene was parsed and a frame of it is in a surface.
        case drawing(LoadReport)
        /// The engine did not load the item at all.
        case refused(String)
        /// The scene was parsed and the renderer gave it up (`owe_scene_wallpaper_backend_failure`).
        case backendFailure(String, LoadReport?)
        case timedOut(LoadReport?)
    }

    /// Blocks until the load is decided.
    ///
    /// The engine's first-frame callback alone does not mean that the scene draws: the engine
    /// also raises it when the renderer gives the scene up, so that its own application stops
    /// waiting. Two more things are therefore asked each time round: `backendFailure` (the engine
    /// reports that kind of failure only through a call; it is set before the callback is
    /// raised), and `frameFinished`, whether a frame of the scene really is in a surface.
    func waitForLoad(timeout: Double, backendFailure: () -> String?, frameFinished: () -> Bool) -> LoadOutcome {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while true {
            if let report, report.refused { return .refused(report.reason) }
            let callbackSeen = firstFrame
            condition.unlock()
            let failure = backendFailure()
            let finished = failure == nil && callbackSeen && frameFinished()
            condition.lock()
            if let failure { return .backendFailure(failure, report) }
            if finished, let report { return .drawing(report) }
            if Date() >= deadline { return .timedOut(report) }
            _ = condition.wait(until: min(deadline, Date().addingTimeInterval(callbackSeen ? 0.002 : 0.02)))
        }
    }

    func forgetPreviews() {
        condition.lock()
        previews = []
        condition.unlock()
    }

    /// The engine's answer to the property document sent after `forgetPreviews`, or nil when
    /// none came in time.
    func waitForPreview(timeout: Double) -> PreviewAnswer? {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while previews.isEmpty {
            if !condition.wait(until: deadline) { break }
        }
        return previews.last
    }
}

// MARK: - The hooks the engine calls. Plain C functions: they capture nothing and reach the
// process-wide objects below.

/// Set once in `WMHost.init`, before the engine can call anything.
nonisolated(unsafe) var sharedSignals: EngineSignals!
nonisolated(unsafe) var sharedBoard: FrameBoard!
nonisolated(unsafe) var sharedLogSink: (@Sendable (EngineLogLine) -> Void)!
nonisolated(unsafe) var sharedAudioSink: (@Sendable () -> Void)!

func engineLogHook(level: Int32, file: UnsafePointer<CChar>?, line: Int32, message: UnsafePointer<CChar>?) {
    guard let message else { return }
    let entry = EngineLogLine(level: Int(level), text: String(cString: message))
    sharedSignals.noteLog(entry)
    sharedLogSink(entry)
}

func engineFirstFrameHook(_: UnsafeMutableRawPointer?) {
    sharedSignals.noteFirstFrame()
}

func engineRenderFailureHook(_: UnsafeMutableRawPointer?) {
    sharedSignals.noteRenderFailure()
}

/// The engine says whether the scene it shows reads the audio spectrum (a shader with
/// `g_AudioSpectrum...`, a script with `registerAudioBuffers`). The host captures no sound
/// itself: it hands the engine the agent's ring when an `audio` request gave one, and silence
/// otherwise; the client is told once per load which of the two, and `stats.readsAudio` says it.
func engineAudioRequirementHook(_: UnsafeMutableRawPointer?, required: Bool) {
    sharedSignals.noteAudioRequirement(required)
    if required { sharedAudioSink() }
}

/// `engine.openUserShortcut(name)` of a scene script. The host never acts on it: the value of a
/// user property must not start anything on this Mac. It is logged and dropped.
func engineUserShortcutHook(_: UnsafeMutableRawPointer?, name: UnsafePointer<CChar>?, value: UnsafePointer<CChar>?) {
    let property = name.map { String(cString: $0) } ?? ""
    let entry = EngineLogLine(level: 1, text: "the scene asked the host to open the user shortcut of property \"\(EngineLogLine.summary(of: property, limit: 80))\"; this host never does that")
    _ = value
    sharedSignals.noteLog(entry)
    sharedLogSink(entry)
}

func engineLoadReportHook(_: UnsafeMutableRawPointer?, report: UnsafePointer<owe_dg_load_report>?) {
    guard let report = report?.pointee else { return }
    let counts = EngineLoadCounts(canvasWidth: Int(report.canvas_width), canvasHeight: Int(report.canvas_height),
                                  drawableObjects: Int(report.drawable_objects), drawableBuilt: Int(report.drawable_built),
                                  objectsFailed: Int(report.objects_failed), entriesIgnored: Int(report.entries_ignored),
                                  objectsIncomplete: Int(report.objects_incomplete))
    sharedSignals.noteLoadReport(.init(refused: Int(report.outcome) != Int(OWE_DG_LOAD_PARSED),
                                       reason: report.reason.map { String(cString: $0) } ?? "", counts: counts))
}

func enginePreviewHook(_: UnsafeMutableRawPointer?, applied: Bool, deferred: UnsafePointer<UnsafePointer<CChar>?>?, count: Int) {
    var names: [String] = []
    if let deferred {
        for index in 0..<count {
            if let name = deferred[index] { names.append(String(cString: name)) }
        }
    }
    sharedSignals.notePreview(.init(applied: applied, deferred: names))
}

func engineAcquireHook(_: UnsafeMutableRawPointer?, width: UInt32, height: UInt32) -> Unmanaged<IOSurfaceRef>? {
    sharedBoard.acquire(width: width, height: height).map { Unmanaged.passUnretained($0) }
}

func engineDoneHook(_: UnsafeMutableRawPointer?, surface: IOSurfaceRef?, ok: Bool, gpuSeconds: Double) {
    guard let surface else { return }
    sharedBoard.done(surface: surface, ok: ok, gpuSeconds: gpuSeconds)
}
