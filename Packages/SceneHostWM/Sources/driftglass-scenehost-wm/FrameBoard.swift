import CWallpaperMachine
import Foundation
import IOSurface
import SceneHostProtocol

/// The surface pool and the frame bookkeeping, shared between the control queue and the engine's
/// threads. The engine paces itself: once per frame its render thread asks for a surface
/// (`acquire`), and a Metal completion thread says when the frame is in it (`done`). Both arrive
/// here; nothing else of the host runs on those threads.
///
/// The surface rules are those of protocol v1 (README of SceneHostKit, "Who may touch a
/// surface"): never the surface of the last `frame` event, never a surface that is in use, the
/// attachment set to -1 before the second use-count check, and the frame number stamped before
/// the `frame` line is written.
final class FrameBoard: @unchecked Sendable {
    private let lock = NSLock()
    private let output: EventOutput

    private var surfaces: [IOSurfaceRef] = []
    /// Surfaces of pools that were cleared while the engine may still be drawing: the render
    /// thread gets a surface as a plain pointer (`acquire`) and makes a Metal texture for it
    /// after the lock is released. They are kept until the engine's threads are joined
    /// (`releaseRetired`). Before that, letting the pool go while a frame was being started was
    /// a use of freed memory on the render thread (a segmentation fault, seen through the agent
    /// when a resize followed a load at once).
    private var retired: [IOSurfaceRef] = []
    private var generation = 0
    private var width = 0
    private var height = 0
    private var lastPublished: Int?
    private var cursor = 0
    /// The surface the engine is drawing into, with the wall time and the scene clock of the
    /// moment it was handed out. One frame at a time, as in SceneHostRuntime.
    private var flight: (index: Int, started: Double, clock: Double)?
    /// False while a load is being answered: frames are drawn but not announced, because the
    /// client does not have the pool yet. The newest finished one is kept and becomes the first
    /// `frame` event.
    private var publishing = false
    private var held: (index: Int, clock: Double, renderMs: Double, gpuMs: Double)?
    private var frameNumber: Int64 = 0
    private var skipped: Int64 = 0
    private var failedFrames: Int64 = 0
    private var lastClock: Double = 0
    private var lastFailureReport: Double = 0

    init(output: EventOutput) {
        self.output = output
    }

    struct Counters {
        var frames: Int64
        var skipped: Int64
        var failedFrames: Int64
        var lastClock: Double
    }

    var counters: Counters {
        lock.lock(); defer { lock.unlock() }
        return Counters(frames: frameNumber, skipped: skipped, failedFrames: failedFrames, lastClock: lastClock)
    }

    /// Whether a frame drawn since `install` is waiting in a surface to become the first `frame` event.
    var hasFinishedFrame: Bool {
        lock.lock(); defer { lock.unlock() }
        return held != nil
    }

    /// A new pool. Frames are not announced until `startPublishing`.
    func install(surfaces new: [IOSurfaceRef], generation newGeneration: Int, width newWidth: Int, height newHeight: Int,
                 keepNumbering: Bool, clock: Double) {
        lock.lock(); defer { lock.unlock() }
        // A pool is only installed while no engine runs, but the rule costs nothing here either.
        retired.append(contentsOf: surfaces)
        surfaces = new
        generation = newGeneration
        width = newWidth
        height = newHeight
        lastPublished = nil
        cursor = 0
        flight = nil
        publishing = false
        held = nil
        lastClock = clock
        if !keepNumbering {
            frameNumber = 0
            skipped = 0
            failedFrames = 0
        }
    }

    /// No pool: the engine's requests are refused from now on. The surfaces themselves stay
    /// alive until `releaseRetired`.
    func clear() {
        lock.lock(); defer { lock.unlock() }
        retired.append(contentsOf: surfaces)
        surfaces = []
        lastPublished = nil
        flight = nil
        publishing = false
        held = nil
    }

    /// The engine's threads are gone (its scene object was shut down and deleted, or there never
    /// was one) and its table of textures is empty: nothing can hold a pointer to a surface of
    /// a cleared pool any more.
    func releaseRetired() {
        lock.lock()
        let old = retired
        retired = []
        lock.unlock()
        // Released outside the lock.
        _ = old
    }

    /// The pool is with the client and the request is answered: frames are announced from now
    /// on, starting with the one that is already finished.
    func startPublishing() {
        lock.lock(); defer { lock.unlock() }
        guard !surfaces.isEmpty, !publishing else { return }
        publishing = true
        if let first = held {
            held = nil
            publish(index: first.index, clock: first.clock, renderMs: first.renderMs, gpuMs: first.gpuMs)
        }
    }

    /// Caller holds the lock. The frame line is written inside it, so that frame numbers reach
    /// the client in order.
    private func publish(index: Int, clock: Double, renderMs: Double, gpuMs: Double) {
        frameNumber += 1
        SceneSurface.setFrameNumber(surfaces[index], frameNumber)
        lastPublished = index
        lastClock = clock
        output.send(.frame(FrameEvent(generation: generation, surface: index, frame: frameNumber, time: clock,
                                      renderMilliseconds: renderMs, gpuMilliseconds: gpuMs)))
    }

    // MARK: The engine's threads

    /// Render thread. A surface that is safe to draw into, or nil to skip the frame.
    func acquire(width wanted: UInt32, height wantedHeight: UInt32) -> IOSurfaceRef? {
        lock.lock(); defer { lock.unlock() }
        guard !surfaces.isEmpty else { return nil }
        guard Int(wanted) == width, Int(wantedHeight) == height, flight == nil else {
            if publishing { skipped += 1 }
            return nil
        }
        for step in 0..<surfaces.count {
            let index = (cursor + step) % surfaces.count
            if index == lastPublished || index == held?.index { continue }
            let surface = surfaces[index]
            if IOSurfaceIsInUse(surface) { continue }
            SceneSurface.setFrameNumber(surface, SceneHostProtocolVersion.frameAttachmentDrawing)
            if IOSurfaceIsInUse(surface) { continue }
            cursor = (index + 1) % surfaces.count
            flight = (index, ProcessMetrics.monotonicSeconds(), owe_dg_scene_clock())
            return surface
        }
        if publishing { skipped += 1 }
        return nil
    }

    /// Metal completion thread. The surface holds the frame (or the frame failed).
    func done(surface: IOSurfaceRef, ok: Bool, gpuSeconds: Double) {
        lock.lock(); defer { lock.unlock() }
        guard let current = flight, current.index < surfaces.count, surfaces[current.index] === surface else { return }
        flight = nil
        guard ok else {
            skipped += 1
            failedFrames += 1
            let now = ProcessMetrics.monotonicSeconds()
            if publishing, now - lastFailureReport > 5 {
                lastFailureReport = now
                output.send(.error(text: "frame failed: the GPU did not complete it", fatal: false))
            }
            return
        }
        let renderMs = (ProcessMetrics.monotonicSeconds() - current.started) * 1000
        let gpuMs = gpuSeconds.isFinite && gpuSeconds > 0 ? gpuSeconds * 1000 : 0
        if publishing {
            publish(index: current.index, clock: current.clock, renderMs: renderMs, gpuMs: gpuMs)
        } else {
            held = (current.index, current.clock, renderMs, gpuMs)
        }
    }
}
