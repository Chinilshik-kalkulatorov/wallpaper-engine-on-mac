import Foundation
import Synchronization

/// The shape of a stream of sound: frames per second and how many channels the source had.
/// Frames always travel as interleaved 32-bit float stereo; a mono source is written with its
/// one channel on both sides (`sourceChannels` 1).
public struct PCMFormat: Equatable, Sendable, Codable {
    public var sampleRate: Double
    /// 2 for a stereo source, 1 for a mono source whose channel is copied to both sides.
    public var sourceChannels: Int

    public init(sampleRate: Double, sourceChannels: Int) {
        self.sampleRate = sampleRate
        self.sourceChannels = sourceChannels
    }

    public var isStereo: Bool { sourceChannels >= 2 }
}

/// Where captured or generated sound goes (docs/02-architecture.md, "Agent: audio response").
///
/// The writer of the shared ring of SceneHostKit takes this place in the second stage of
/// increment 6; until then the helper writes into a `PCMMeter` and the agent's synthetic sources
/// into an in-process `PCMRing`. One writer at a time.
public protocol PCMSink: AnyObject, Sendable {
    /// A stream begins with this format. Not called on a real-time thread.
    func begin(_ format: PCMFormat)
    /// Interleaved stereo float frames (`count` frames, `2 * count` floats). Called on the
    /// real-time thread of an audio device: it must not allocate, lock, log or call
    /// Objective-C.
    func write(_ frames: UnsafePointer<Float>, count: Int)
    /// The stream ended (the device stopped, the source was switched off). Not real-time.
    func end()
}

/// What reads a stream of frames (the agent's analysis). Positions count frames since the
/// first one ever written, so a reader keeps its own cursor.
public protocol PCMReader: AnyObject, Sendable {
    /// The format of the stream that is being written, or nil while nothing is.
    var format: PCMFormat? { get }
    /// Frames written so far (all streams together).
    var framesWritten: UInt64 { get }
    /// Monotonic seconds (`ProcessInfo.systemUptime`) of the last write, 0 before the first.
    var lastWriteTime: TimeInterval { get }
    /// Copies `count` interleaved stereo frames starting at `position` into `buffer` (which
    /// holds `2 * count` floats). False when they are not there (not written yet, or already
    /// overwritten).
    func read(from position: UInt64, count: Int, into buffer: UnsafeMutablePointer<Float>) -> Bool
}

/// An in-process ring of interleaved stereo frames: one writer (which may be a real-time
/// thread: a write is a copy and one atomic store), any number of readers. A reader checks after
/// its copy that the writer did not overtake it.
public final class PCMRing: PCMSink, PCMReader, @unchecked Sendable {
    public let capacity: Int
    private let mask: UInt64
    private let storage: UnsafeMutablePointer<Float>
    private let written = Atomic<UInt64>(0)
    /// Bit pattern of the monotonic time of the last write.
    private let lastWrite = Atomic<UInt64>(0)
    private let state = Mutex<PCMFormat?>(nil)

    /// `capacity` frames, rounded up to a power of two (default about 2.7 s at 48 kHz).
    public init(capacity: Int = 131_072) {
        var size = 1
        while size < max(capacity, 4096) { size <<= 1 }
        self.capacity = size
        mask = UInt64(size - 1)
        storage = UnsafeMutablePointer<Float>.allocate(capacity: size * 2)
        storage.initialize(repeating: 0, count: size * 2)
    }

    deinit {
        storage.deallocate()
    }

    public func begin(_ format: PCMFormat) {
        state.withLock { $0 = format }
    }

    public func end() {
        state.withLock { $0 = nil }
    }

    public var format: PCMFormat? { state.withLock { $0 } }

    public func write(_ frames: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        let start = written.load(ordering: .relaxed)
        var done = 0
        // More than the ring holds: only the newest frames matter.
        var source = frames
        var remaining = count
        if remaining > capacity {
            source = frames + (remaining - capacity) * 2
            remaining = capacity
        }
        let first = start + UInt64(count - remaining)
        while done < remaining {
            let slot = Int((first + UInt64(done)) & mask)
            let run = min(remaining - done, capacity - slot)
            (storage + slot * 2).update(from: source + done * 2, count: run * 2)
            done += run
        }
        lastWrite.store(ProcessInfo.processInfo.systemUptime.bitPattern, ordering: .relaxed)
        written.store(start + UInt64(count), ordering: .releasing)
    }

    public var framesWritten: UInt64 { written.load(ordering: .acquiring) }

    public var lastWriteTime: TimeInterval { Double(bitPattern: lastWrite.load(ordering: .relaxed)) }

    public func read(from position: UInt64, count: Int, into buffer: UnsafeMutablePointer<Float>) -> Bool {
        guard count > 0, count <= capacity else { return false }
        let end = written.load(ordering: .acquiring)
        guard position + UInt64(count) <= end, end - position <= UInt64(capacity) else { return false }
        var done = 0
        while done < count {
            let slot = Int((position + UInt64(done)) & mask)
            let run = min(count - done, capacity - slot)
            (buffer + done * 2).update(from: storage + slot * 2, count: run * 2)
            done += run
        }
        // The writer may have gone round while the copy was made.
        let after = written.load(ordering: .acquiring)
        return after - position <= UInt64(capacity)
    }
}

/// Counts what passes and remembers the loudest sample, then hands the frames on (or not).
/// The helper reports these figures in its status file, so that the owner's own agent can show
/// that system sound is captured. Real-time safe: two atomic operations per write.
public final class PCMMeter: PCMSink, @unchecked Sendable {
    private let next: (any PCMSink)?
    private let frames = Atomic<UInt64>(0)
    private let peakBits = Atomic<UInt32>(0)
    private let state = Mutex<PCMFormat?>(nil)

    public init(next: (any PCMSink)? = nil) {
        self.next = next
    }

    public func begin(_ format: PCMFormat) {
        state.withLock { $0 = format }
        next?.begin(format)
    }

    public func end() {
        state.withLock { $0 = nil }
        next?.end()
    }

    public func write(_ pointer: UnsafePointer<Float>, count: Int) {
        var loudest: Float = 0
        for index in 0..<(count * 2) {
            let value = abs(pointer[index])
            if value > loudest, value.isFinite { loudest = value }
        }
        frames.add(UInt64(count), ordering: .relaxed)
        var current = peakBits.load(ordering: .relaxed)
        while Float(bitPattern: current) < loudest {
            let (exchanged, original) = peakBits.compareExchange(expected: current, desired: loudest.bitPattern, ordering: .relaxed)
            if exchanged { break }
            current = original
        }
        next?.write(pointer, count: count)
    }

    public var format: PCMFormat? { state.withLock { $0 } }
    public var framesCounted: UInt64 { frames.load(ordering: .relaxed) }

    /// The loudest sample since the last call, and starts over.
    public func takePeak() -> Float {
        Float(bitPattern: peakBits.exchange(0, ordering: .relaxed))
    }
}
