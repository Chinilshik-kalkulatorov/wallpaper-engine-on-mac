import Darwin
import Foundation

/// What a feeder has done so far.
public struct AudioFeedStatistics: Sendable, Equatable {
    /// Frames of the ring handed to the sink since the feeder was made.
    public var frames: Int64 = 0
    /// Frames the ring overwrote before they could be handed on.
    public var skippedFrames: Int64 = 0
    /// New generations seen (the writer began again).
    public var restarts: Int = 0
    /// True while a ring is open and the feeder runs.
    public var reading = false
    /// The sample rate of the newest frames (0: none yet).
    public var sampleRate = 0
    /// The largest absolute sample of the newest 1/30 s, 0 when nothing new arrived for 250 ms
    /// (only with `measuresNewestPeak`).
    public var newestPeak: Double = 0
    /// Why no ring is read, when one is configured and none is open.
    public var problem: String?
}

/// Reads a ring on a thread of its own and hands every new frame to a sink: what a scene host
/// does with the `audio` request. It wakes every 8 ms (between 5 and 10 ms as the contract
/// asks) while it runs, and not at all otherwise.
///
/// It runs while three things hold: a ring is configured, `enabled` is true, and the host is
/// active (a scene is loaded and plays). It opens the ring when it starts, tries again once a
/// second when that fails (the reason is in `statistics.problem`), and opens it again when
/// another file was put at the path (the agent made a new ring).
public final class AudioRingFeeder: @unchecked Sendable {
    /// Gets interleaved stereo frames (finite, -1...1) and what the read said about them. Called
    /// on the feeder's own queue; the pointer is valid only during the call.
    public typealias Sink = @Sendable (_ samples: UnsafePointer<Float>, _ read: AudioRingRead) -> Void

    /// How often the feeder wakes while it runs.
    public static let period: Double = 0.008
    /// The most frames one read takes (more wait for the next read in the same wake-up).
    public static let readFrames = 8192

    private let queue: DispatchQueue
    private let sink: Sink
    private let measuresNewestPeak: Bool
    private let lock = NSLock()

    // Under `lock`.
    private var ringPath: String?
    private var enabled = false
    private var active = false
    private var stats = AudioFeedStatistics()

    // Only on `queue`.
    private var timer: DispatchSourceTimer?
    private var reader: AudioRingReader?
    private var buffer: UnsafeMutablePointer<Float>
    private var newest: UnsafeMutablePointer<Float>
    private var lastOpenAttempt: Double = -10
    private var lastIdentityCheck: Double = 0
    private var lastNewFramesAt: Double = -10

    public init(label: String, measuresNewestPeak: Bool = false, sink: @escaping Sink) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        self.sink = sink
        self.measuresNewestPeak = measuresNewestPeak
        buffer = .allocate(capacity: Self.readFrames * 2)
        newest = .allocate(capacity: 384_000 / 30 * 2 + 16)
    }

    deinit {
        timer?.cancel()
        buffer.deallocate()
        newest.deallocate()
    }

    public var statistics: AudioFeedStatistics { lock.withLock { stats } }

    /// The ring and whether sound is wanted (the `audio` request). When a ring is given and
    /// `enabled` is true, the ring is opened at once and the reason is thrown when that fails;
    /// the feeder then keeps no ring (whatever it had before) and the sink gets nothing. Nil or
    /// `enabled` false: the feeder stops and the sink gets nothing (silence).
    public func configure(ring: String?, enabled: Bool) throws(AudioRingError) {
        var opened: AudioRingReader?
        if let ring, enabled {
            do {
                opened = try AudioRingReader(path: ring)
            } catch {
                try? configure(ring: nil, enabled: false)
                lock.withLock { stats.problem = error.description }
                throw error
            }
        }
        let path = opened == nil ? nil : ring
        lock.withLock {
            ringPath = path
            self.enabled = enabled
            if path == nil { stats.problem = nil }
        }
        queue.sync {
            reader = opened
            lastOpenAttempt = ProcessMetricsClock.now()
            lastIdentityCheck = lastOpenAttempt
            reschedule()
        }
    }

    /// Whether the host plays a scene (loaded, not paused). The feeder rests otherwise.
    public func setActive(_ active: Bool) {
        let changed = lock.withLock { () -> Bool in
            defer { self.active = active }
            return self.active != active
        }
        guard changed else { return }
        queue.async { self.reschedule() }
    }

    /// True when a ring is configured and enabled (whether or not the host is active).
    public var delivers: Bool { lock.withLock { ringPath != nil && enabled } }

    // MARK: On the queue

    private func reschedule() {
        let (path, run) = lock.withLock { (ringPath, ringPath != nil && enabled && active) }
        if run, timer == nil {
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + Self.period, repeating: Self.period, leeway: .milliseconds(1))
            source.setEventHandler { [weak self] in self?.tick() }
            timer = source
            source.resume()
        } else if !run, let source = timer {
            source.cancel()
            timer = nil
        }
        if path == nil { reader = nil }
        let reading = run && reader != nil
        lock.withLock {
            stats.reading = reading
            if !run { stats.newestPeak = 0 }
        }
    }

    private func tick() {
        let now = ProcessMetricsClock.now()
        guard let path = lock.withLock({ ringPath }) else { return }
        // Another file at the path (the agent made a new ring): open the new one.
        if let current = reader, now - lastIdentityCheck >= 1 {
            lastIdentityCheck = now
            var info = stat()
            if stat(path, &info) != 0 || info.st_ino != current.fileIdentity.inode || info.st_dev != current.fileIdentity.device {
                reader = nil
            }
        }
        if reader == nil {
            guard now - lastOpenAttempt >= 1 else { return }
            lastOpenAttempt = now
            do {
                reader = try AudioRingReader(path: path)
                lock.withLock { stats.problem = nil; stats.reading = true }
            } catch {
                lock.withLock { stats.problem = error.description; stats.reading = false }
                return
            }
        }
        guard let reader else { return }
        if let stopped = reader.stopped {
            self.reader = nil
            lock.withLock { stats.problem = stopped.description; stats.reading = false }
            return
        }
        var handed: Int64 = 0, skipped: Int64 = 0, restarts = 0, rate = 0
        for _ in 0..<8 {
            let read = reader.read(into: buffer, maximumFrames: Self.readFrames)
            skipped += Int64(read.skippedFrames)
            if read.restarted { restarts += 1 }
            guard read.frames > 0 else { break }
            rate = read.sampleRate
            sink(UnsafePointer(buffer), read)
            handed += Int64(read.frames)
            if read.frames < Self.readFrames { break }
        }
        if handed > 0 { lastNewFramesAt = now }
        var peak: Double = 0
        if measuresNewestPeak, now - lastNewFramesAt < 0.25 {
            let rateNow = rate > 0 ? rate : lock.withLock { stats.sampleRate }
            let count = max(1, min(384_000 / 30, rateNow / 30))
            let newestRead = reader.readNewest(count, into: newest)
            var largest: Float = 0
            for index in 0..<(newestRead.frames * 2) { largest = max(largest, abs(newest[index])) }
            peak = Double(largest)
        }
        lock.withLock {
            stats.frames += handed
            stats.skippedFrames += skipped
            stats.restarts += restarts
            if rate > 0 { stats.sampleRate = rate }
            stats.newestPeak = peak
        }
    }
}

/// A monotonic clock in seconds (the feeder's and the pump's).
enum ProcessMetricsClock {
    static func now() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
    }
}
