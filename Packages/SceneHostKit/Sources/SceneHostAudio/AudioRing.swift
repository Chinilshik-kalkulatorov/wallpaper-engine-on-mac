import CSceneHostAudio
import Darwin
import Foundation

// The audio ring: one file, one writer, any number of readers. The layout is specified in the
// README of this package ("The audio ring") and in `dg_audio_ring.h`; these are its Swift types.
// Foundation and Darwin only. Written for Driftglass.

/// Sizes and limits of the ring file.
public enum AudioRingLayout {
    public static let magic: UInt32 = DG_AUDIO_RING_MAGIC
    public static let version: UInt32 = DG_AUDIO_RING_VERSION
    public static let headerBytes = Int(DG_AUDIO_RING_HEADER_BYTES)
    public static let channels = Int(DG_AUDIO_RING_CHANNELS)
    /// 65536 frames: 1.37 s at 48 kHz.
    public static let defaultCapacityFrames = Int(DG_AUDIO_RING_DEFAULT_CAPACITY)
    public static let capacityRange = Int(DG_AUDIO_RING_MIN_CAPACITY)...Int(DG_AUDIO_RING_MAX_CAPACITY)
    public static let sampleRateRange = Int(DG_AUDIO_RING_MIN_SAMPLE_RATE)...Int(DG_AUDIO_RING_MAX_SAMPLE_RATE)

    /// Bytes of a ring file with this capacity.
    public static func fileSize(capacityFrames: Int) -> Int {
        headerBytes + capacityFrames * channels * MemoryLayout<Float>.size
    }

    /// The most frames one write puts into the ring before it publishes them.
    public static func maximumWriteFrames(capacityFrames: Int) -> Int {
        capacityFrames / 4
    }

    /// CLOCK_UPTIME_RAW in nanoseconds, the clock of the ring's time fields.
    public static func nowNanoseconds() -> UInt64 {
        dg_ar_now_ns()
    }
}

/// `helper_state`: what the audio helper is doing.
public enum AudioRingHelperState: UInt32, Sendable, Equatable, CaseIterable {
    case notRunning = 0
    case idle = 1
    case capturing = 2
    case failed = 3

    /// The word of the agent's status (`state.audio.helper`) for this state.
    public var word: String {
        switch self {
        case .notRunning: return "not-running"
        case .idle: return "idle"
        case .capturing: return "capturing"
        case .failed: return "failed"
        }
    }
}

/// `permission`: the system-audio permission as the helper read it.
public enum AudioRingPermission: UInt32, Sendable, Equatable, CaseIterable {
    case unknown = 0
    case granted = 1
    case denied = 2
    case notDetermined = 3

    /// The word of the agent's status (`state.audio.permission`).
    public var word: String {
        switch self {
        case .unknown: return "unknown"
        case .granted: return "granted"
        case .denied: return "denied"
        case .notDetermined: return "not-determined"
        }
    }
}

/// Why a ring file cannot be used. Every case names the reason in `description`.
public enum AudioRingError: Error, Equatable, CustomStringConvertible, Sendable {
    case notAbsolute(String)
    case missing(String)
    case notAFile(String)
    case cannotOpen(String, errno: Int32)
    case tooSmall(bytes: Int)
    case wrongMagic(UInt32)
    case wrongVersion(UInt32)
    case wrongHeaderSize(UInt32)
    case wrongChannelCount(UInt32)
    case badCapacity(UInt32)
    case badMaximumWrite(UInt32)
    case badSampleRate(Int)
    case shorterThanItsCapacity(bytes: Int, needed: Int)
    case cannotMap(errno: Int32)
    case cannotCreate(String, errno: Int32)
    case shrank(bytes: Int, needed: Int)

    public var description: String {
        switch self {
        case .notAbsolute(let path): return "the ring path is not absolute: \(path)"
        case .missing(let path): return "the ring file does not exist: \(path)"
        case .notAFile(let path): return "the ring path is not a regular file: \(path)"
        case .cannotOpen(let path, let code): return "the ring file cannot be opened (\(String(cString: strerror(code)))): \(path)"
        case .tooSmall(let bytes): return "the ring file has \(bytes) bytes, fewer than its header of \(AudioRingLayout.headerBytes)"
        case .wrongMagic(let value): return String(format: "the ring file does not start with \"DGAR\" (0x%08x)", value)
        case .wrongVersion(let value): return "the ring file has layout version \(value); this reader knows version \(AudioRingLayout.version)"
        case .wrongHeaderSize(let value): return "the ring header says it has \(value) bytes; the layout has \(AudioRingLayout.headerBytes)"
        case .wrongChannelCount(let value): return "the ring says it has \(value) channels; the layout has \(AudioRingLayout.channels)"
        case .badCapacity(let value): return "the ring capacity of \(value) frames is not a power of two between \(AudioRingLayout.capacityRange.lowerBound) and \(AudioRingLayout.capacityRange.upperBound)"
        case .badMaximumWrite(let value): return "the ring's largest write of \(value) frames is not a quarter of its capacity"
        case .badSampleRate(let value): return "the ring's sample rate of \(value) Hz is outside \(AudioRingLayout.sampleRateRange.lowerBound)...\(AudioRingLayout.sampleRateRange.upperBound)"
        case .shorterThanItsCapacity(let bytes, let needed): return "the ring file has \(bytes) bytes; its capacity needs \(needed)"
        case .cannotMap(let code): return "the ring file cannot be mapped (\(String(cString: strerror(code))))"
        case .cannotCreate(let path, let code): return "the ring file cannot be made (\(String(cString: strerror(code)))): \(path)"
        case .shrank(let bytes, let needed): return "the ring file shrank to \(bytes) bytes while it was read; it needs \(needed)"
        }
    }
}

/// Everything the header says at one moment: the writer's fields and the control fields.
public struct AudioRingStatus: Sendable, Equatable {
    public var capacityFrames: Int
    public var sampleRate: Int
    /// 0 until a writer began; different for every writer that began.
    public var generation: UInt64
    public var framesWritten: UInt64
    public var running: Bool
    public var writerPID: Int32
    /// CLOCK_UPTIME_RAW in nanoseconds at the last write (0: never).
    public var lastWriteNanoseconds: UInt64
    // Control (agent).
    public var wanted: Bool
    public var wantedSequence: UInt32
    // Control (helper). A raw value this layout does not know reads as nil.
    public var helperState: AudioRingHelperState?
    public var permission: AudioRingPermission?
    public var errorCode: Int32
    public var helperPID: Int32
    public var helperSequence: UInt32
    public var helperUpdatedNanoseconds: UInt64

    /// Seconds since the last write, or nil when nothing was ever written.
    public var secondsSinceLastWrite: Double? {
        guard lastWriteNanoseconds > 0 else { return nil }
        let now = AudioRingLayout.nowNanoseconds()
        return now >= lastWriteNanoseconds ? Double(now - lastWriteNanoseconds) / 1e9 : 0
    }
}

/// Reads the header's fields with acquire loads.
@inline(__always)
func readStatus(_ base: UnsafeRawPointer, capacity: Int) -> AudioRingStatus {
    AudioRingStatus(
        capacityFrames: capacity,
        sampleRate: Int(dg_ar_load_u32(base, DG_AR_SAMPLE_RATE)),
        generation: dg_ar_load_u64(base, DG_AR_GENERATION),
        framesWritten: dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN),
        running: dg_ar_load_u32(base, DG_AR_RUNNING) != 0,
        writerPID: dg_ar_load_i32(base, DG_AR_WRITER_PID),
        lastWriteNanoseconds: dg_ar_load_u64(base, DG_AR_LAST_WRITE_NS),
        wanted: dg_ar_load_u32(base, DG_AR_WANTED) != 0,
        wantedSequence: dg_ar_load_u32(base, DG_AR_WANTED_SEQUENCE),
        helperState: AudioRingHelperState(rawValue: dg_ar_load_u32(base, DG_AR_HELPER_STATE)),
        permission: AudioRingPermission(rawValue: dg_ar_load_u32(base, DG_AR_PERMISSION)),
        errorCode: dg_ar_load_i32(base, DG_AR_ERROR_CODE),
        helperPID: dg_ar_load_i32(base, DG_AR_HELPER_PID),
        helperSequence: dg_ar_load_u32(base, DG_AR_HELPER_SEQUENCE),
        helperUpdatedNanoseconds: dg_ar_load_u64(base, DG_AR_HELPER_UPDATED_NS))
}

/// The static part of a header, checked. Throws for anything a hostile or damaged file can hold.
struct RingGeometry {
    var capacity: Int
    var maximumWrite: Int
    var neededBytes: Int

    static func check(header: UnsafeRawPointer, fileBytes: Int) throws(AudioRingError) -> RingGeometry {
        guard fileBytes >= AudioRingLayout.headerBytes else { throw .tooSmall(bytes: fileBytes) }
        func field(_ offset: Int) -> UInt32 { UInt32(littleEndian: header.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        let magic = field(Int(DG_AR_MAGIC))
        guard magic == AudioRingLayout.magic else { throw .wrongMagic(magic) }
        let version = field(Int(DG_AR_VERSION))
        guard version == AudioRingLayout.version else { throw .wrongVersion(version) }
        let headerSize = field(Int(DG_AR_HEADER_BYTES))
        guard headerSize == UInt32(AudioRingLayout.headerBytes) else { throw .wrongHeaderSize(headerSize) }
        let channels = field(Int(DG_AR_CHANNELS))
        guard channels == UInt32(AudioRingLayout.channels) else { throw .wrongChannelCount(channels) }
        let capacity = field(Int(DG_AR_CAPACITY))
        guard AudioRingLayout.capacityRange.contains(Int(capacity)), capacity & (capacity - 1) == 0 else { throw .badCapacity(capacity) }
        let maximumWrite = field(Int(DG_AR_MAX_WRITE))
        guard Int(maximumWrite) == AudioRingLayout.maximumWriteFrames(capacityFrames: Int(capacity)) else { throw .badMaximumWrite(maximumWrite) }
        let needed = AudioRingLayout.fileSize(capacityFrames: Int(capacity))
        guard fileBytes >= needed else { throw .shorterThanItsCapacity(bytes: fileBytes, needed: needed) }
        return RingGeometry(capacity: Int(capacity), maximumWrite: Int(maximumWrite), neededBytes: needed)
    }
}

/// Opens a path for the ring, refusing what is not a regular file. Returns the descriptor and its size.
private func openRing(_ path: String, writable: Bool) throws(AudioRingError) -> (descriptor: Int32, bytes: Int) {
    guard path.hasPrefix("/") else { throw .notAbsolute(path) }
    // O_NOFOLLOW is not used: the agent's run-time directory may be reached through a link.
    // O_NONBLOCK keeps a named pipe put in the ring's place from blocking the open.
    let descriptor = open(path, (writable ? O_RDWR : O_RDONLY) | O_CLOEXEC | O_NONBLOCK)
    guard descriptor >= 0 else {
        let code = errno
        throw code == ENOENT ? .missing(path) : .cannotOpen(path, errno: code)
    }
    var info = stat()
    guard fstat(descriptor, &info) == 0 else {
        let code = errno
        close(descriptor)
        throw .cannotOpen(path, errno: code)
    }
    guard (info.st_mode & S_IFMT) == S_IFREG else {
        close(descriptor)
        throw .notAFile(path)
    }
    return (descriptor, Int(info.st_size))
}

/// Reads the first 4096 bytes with `pread`, so that the header is checked before anything is mapped.
private func readHeader(_ descriptor: Int32, bytes: Int) throws(AudioRingError) -> RingGeometry {
    guard bytes >= AudioRingLayout.headerBytes else { throw .tooSmall(bytes: bytes) }
    let header = UnsafeMutableRawPointer.allocate(byteCount: AudioRingLayout.headerBytes, alignment: 16)
    defer { header.deallocate() }
    let got = pread(descriptor, header, AudioRingLayout.headerBytes, 0)
    guard got == AudioRingLayout.headerBytes else { throw .tooSmall(bytes: max(0, got)) }
    return try RingGeometry.check(header: UnsafeRawPointer(header), fileBytes: bytes)
}

// MARK: - The file, for the side that writes (the agent, the audio helper)

/// A ring file mapped for writing. The agent makes it (`create`); the audio helper opens it
/// (`openForWriting`). The mapping lives as long as this object: keep it while a `writer` or
/// `control` made from it is used.
public final class AudioRingFile: @unchecked Sendable {
    public let path: String
    public let capacityFrames: Int
    private let descriptor: Int32
    private let base: UnsafeMutableRawPointer
    private let mappedBytes: Int
    private let maximumWrite: Int

    private init(path: String, descriptor: Int32, base: UnsafeMutableRawPointer, mappedBytes: Int, geometry: RingGeometry) {
        self.path = path
        self.descriptor = descriptor
        self.base = base
        self.mappedBytes = mappedBytes
        self.capacityFrames = geometry.capacity
        self.maximumWrite = geometry.maximumWrite
    }

    deinit {
        munmap(base, mappedBytes)
        close(descriptor)
    }

    /// Makes a new ring at `path` (mode 0600) and returns it mapped. An existing file at the
    /// path is replaced in one step (the new file is written beside it and renamed over it):
    /// a reader that has the old file open keeps reading the old one, whose writer never
    /// writes again, and must open the path again (the agent sends a new `audio` request).
    /// The directory must exist.
    public static func create(at path: String, sampleRate: Int = 48000,
                              capacityFrames: Int = AudioRingLayout.defaultCapacityFrames) throws(AudioRingError) -> AudioRingFile {
        guard path.hasPrefix("/") else { throw .notAbsolute(path) }
        guard AudioRingLayout.capacityRange.contains(capacityFrames), capacityFrames & (capacityFrames - 1) == 0 else {
            throw .badCapacity(UInt32(clamping: capacityFrames))
        }
        guard AudioRingLayout.sampleRateRange.contains(sampleRate) else { throw .badSampleRate(sampleRate) }
        let temporary = path + ".new-\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
        let descriptor = open(temporary, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw .cannotCreate(path, errno: errno) }
        let bytes = AudioRingLayout.fileSize(capacityFrames: capacityFrames)
        guard ftruncate(descriptor, off_t(bytes)) == 0 else {
            let code = errno
            close(descriptor)
            unlink(temporary)
            throw .cannotCreate(path, errno: code)
        }
        guard let mapped = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), mapped != MAP_FAILED else {
            let code = errno
            close(descriptor)
            unlink(temporary)
            throw .cannotMap(errno: code)
        }
        // ftruncate filled the file with zeros: every field not written here is 0.
        func put(_ offset: UInt32, _ value: UInt32) { mapped.storeBytes(of: value.littleEndian, toByteOffset: Int(offset), as: UInt32.self) }
        put(DG_AR_MAGIC, AudioRingLayout.magic)
        put(DG_AR_VERSION, AudioRingLayout.version)
        put(DG_AR_HEADER_BYTES, UInt32(AudioRingLayout.headerBytes))
        put(DG_AR_CHANNELS, UInt32(AudioRingLayout.channels))
        put(DG_AR_CAPACITY, UInt32(capacityFrames))
        put(DG_AR_MAX_WRITE, UInt32(AudioRingLayout.maximumWriteFrames(capacityFrames: capacityFrames)))
        dg_ar_store_u32(mapped, DG_AR_SAMPLE_RATE, UInt32(sampleRate))
        guard rename(temporary, path) == 0 else {
            let code = errno
            munmap(mapped, bytes)
            close(descriptor)
            unlink(temporary)
            throw .cannotCreate(path, errno: code)
        }
        let geometry = RingGeometry(capacity: capacityFrames, maximumWrite: AudioRingLayout.maximumWriteFrames(capacityFrames: capacityFrames),
                                    neededBytes: bytes)
        return AudioRingFile(path: path, descriptor: descriptor, base: mapped, mappedBytes: bytes, geometry: geometry)
    }

    /// Opens an existing ring for writing (the audio helper). The header is checked like a
    /// reader checks it.
    public static func openForWriting(at path: String) throws(AudioRingError) -> AudioRingFile {
        let (descriptor, bytes) = try openRing(path, writable: true)
        let geometry: RingGeometry
        do {
            geometry = try readHeader(descriptor, bytes: bytes)
        } catch {
            close(descriptor)
            throw error
        }
        guard let mapped = mmap(nil, geometry.neededBytes, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), mapped != MAP_FAILED else {
            let code = errno
            close(descriptor)
            throw .cannotMap(errno: code)
        }
        return AudioRingFile(path: path, descriptor: descriptor, base: mapped, mappedBytes: geometry.neededBytes, geometry: geometry)
    }

    /// The writer of this ring. One writer at a time writes a ring (the helper for system sound,
    /// the agent for a synthetic source); it is valid while this object lives.
    public var writer: AudioRingWriter {
        AudioRingWriter(base: base, capacity: capacityFrames, maximumWrite: maximumWrite)
    }

    /// The control fields between the agent and its audio helper.
    public var control: AudioRingControl {
        AudioRingControl(base: base)
    }

    /// Everything the header says now.
    public var status: AudioRingStatus {
        readStatus(UnsafeRawPointer(base), capacity: capacityFrames)
    }
}

// MARK: - Writer

/// Puts frames into the ring. Every write method is safe on a real-time audio thread: it
/// allocates nothing, takes no lock, calls no Objective-C and writes no log; it copies into the
/// mapping and publishes the count with a release store. Not thread-safe against itself: one
/// thread writes.
public struct AudioRingWriter: @unchecked Sendable {
    private let base: UnsafeMutableRawPointer
    private let frames: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let mask: Int
    private let maximumWrite: Int

    init(base: UnsafeMutableRawPointer, capacity: Int, maximumWrite: Int) {
        self.base = base
        self.frames = (base + AudioRingLayout.headerBytes).assumingMemoryBound(to: Float.self)
        self.capacity = capacity
        self.mask = capacity - 1
        self.maximumWrite = maximumWrite
    }

    /// Starts a new generation at this sample rate: readers drop what they had and start again.
    /// Call it once before the first write and again whenever the stream starts anew (another
    /// device, another rate, the helper started again). Not for the real-time thread (it reads
    /// the process id), but it neither allocates nor locks.
    public func begin(sampleRate: Int) {
        let rate = UInt32(clamping: min(max(sampleRate, AudioRingLayout.sampleRateRange.lowerBound), AudioRingLayout.sampleRateRange.upperBound))
        dg_ar_store_u32(base, DG_AR_RUNNING, 0)
        dg_ar_store_u64(base, DG_AR_FRAMES_WRITTEN, 0)
        dg_ar_store_u32(base, DG_AR_SAMPLE_RATE, rate)
        dg_ar_store_i32(base, DG_AR_WRITER_PID, getpid())
        // A new number, never 0, different from the one before. A reader sees the frames count
        // of 0 and the rate above before it sees this.
        let old = dg_ar_load_u64(base, DG_AR_GENERATION)
        let new = old &+ 1 == 0 ? 1 : old &+ 1
        dg_ar_store_u64(base, DG_AR_GENERATION, new)
        dg_ar_store_u64(base, DG_AR_LAST_WRITE_NS, dg_ar_now_ns())
        dg_ar_store_u32(base, DG_AR_RUNNING, 1)
    }

    /// The writer stops (readers see `running` 0). The frames stay readable.
    public func end() {
        dg_ar_store_u32(base, DG_AR_RUNNING, 0)
    }

    /// Frames written in this generation.
    public var framesWritten: UInt64 { dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN) }

    /// Interleaved frames of `channels` channels: 1 is copied to both sides, 2 is taken as it
    /// is, more take the first two. Real-time safe.
    public func write(interleaved samples: UnsafePointer<Float>, channels: Int, frames count: Int) {
        guard count > 0, channels > 0 else { return }
        var done = 0
        while done < count {
            let chunk = min(count - done, maximumWrite)
            let written = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
            var slot = Int(truncatingIfNeeded: written) & mask
            var source = samples + done * channels
            for _ in 0..<chunk {
                let left = source[0]
                frames[slot * 2] = left
                frames[slot * 2 + 1] = channels >= 2 ? source[1] : left
                source += channels
                slot = (slot + 1) & mask
            }
            dg_ar_store_u64(base, DG_AR_FRAMES_WRITTEN, written &+ UInt64(chunk))
            dg_ar_publish_fence()
            done += chunk
        }
        dg_ar_store_u64(base, DG_AR_LAST_WRITE_NS, dg_ar_now_ns())
    }

    /// Interleaved stereo frames. Real-time safe.
    public func write(stereo samples: UnsafePointer<Float>, frames count: Int) {
        guard count > 0 else { return }
        var done = 0
        while done < count {
            let chunk = min(count - done, maximumWrite)
            let written = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
            let slot = Int(truncatingIfNeeded: written) & mask
            let first = min(chunk, capacity - slot)
            (frames + slot * 2).update(from: samples + done * 2, count: first * 2)
            if first < chunk {
                frames.update(from: samples + (done + first) * 2, count: (chunk - first) * 2)
            }
            dg_ar_store_u64(base, DG_AR_FRAMES_WRITTEN, written &+ UInt64(chunk))
            dg_ar_publish_fence()
            done += chunk
        }
        dg_ar_store_u64(base, DG_AR_LAST_WRITE_NS, dg_ar_now_ns())
    }

    /// Two separate channels (a non-interleaved buffer list); `right` nil copies `left` to both
    /// sides (a mono source). Real-time safe.
    public func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames count: Int) {
        guard count > 0 else { return }
        var done = 0
        while done < count {
            let chunk = min(count - done, maximumWrite)
            let written = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
            var slot = Int(truncatingIfNeeded: written) & mask
            for index in done..<(done + chunk) {
                let value = left[index]
                frames[slot * 2] = value
                frames[slot * 2 + 1] = right?[index] ?? value
                slot = (slot + 1) & mask
            }
            dg_ar_store_u64(base, DG_AR_FRAMES_WRITTEN, written &+ UInt64(chunk))
            dg_ar_publish_fence()
            done += chunk
        }
        dg_ar_store_u64(base, DG_AR_LAST_WRITE_NS, dg_ar_now_ns())
    }
}

// MARK: - Control

/// The control fields between the agent and its audio helper, in the ring's header. The agent
/// sets `wanted`; the helper sets the rest. Every access is one atomic load or store; safe from
/// any thread and any process that has the ring mapped for writing.
public struct AudioRingControl: @unchecked Sendable {
    private let base: UnsafeMutableRawPointer

    init(base: UnsafeMutableRawPointer) {
        self.base = base
    }

    /// Set by the agent: true while it wants capture. Every change adds one to `wantedSequence`.
    public var wanted: Bool { dg_ar_load_u32(base, DG_AR_WANTED) != 0 }
    public var wantedSequence: UInt32 { dg_ar_load_u32(base, DG_AR_WANTED_SEQUENCE) }

    public func setWanted(_ wanted: Bool) {
        dg_ar_store_u32(base, DG_AR_WANTED, wanted ? 1 : 0)
        _ = dg_ar_increment_u32(base, DG_AR_WANTED_SEQUENCE)
    }

    /// Set by the helper: its state, what it knows of the permission, the OSStatus of its last
    /// failure (0 for none) and its process id (0 when it ended). The four fields are written
    /// first, then `helper_updated_ns`, then one is added to `helper_sequence`: a reader that
    /// sees the new sequence sees all of them.
    public func setHelper(state: AudioRingHelperState, permission: AudioRingPermission, errorCode: Int32 = 0, pid: Int32 = getpid()) {
        dg_ar_store_u32(base, DG_AR_HELPER_STATE, state.rawValue)
        dg_ar_store_u32(base, DG_AR_PERMISSION, permission.rawValue)
        dg_ar_store_i32(base, DG_AR_ERROR_CODE, errorCode)
        dg_ar_store_i32(base, DG_AR_HELPER_PID, pid)
        dg_ar_store_u64(base, DG_AR_HELPER_UPDATED_NS, dg_ar_now_ns())
        _ = dg_ar_increment_u32(base, DG_AR_HELPER_SEQUENCE)
    }

    public var helperState: AudioRingHelperState? { AudioRingHelperState(rawValue: dg_ar_load_u32(base, DG_AR_HELPER_STATE)) }
    public var permission: AudioRingPermission? { AudioRingPermission(rawValue: dg_ar_load_u32(base, DG_AR_PERMISSION)) }
    public var errorCode: Int32 { dg_ar_load_i32(base, DG_AR_ERROR_CODE) }
    public var helperPID: Int32 { dg_ar_load_i32(base, DG_AR_HELPER_PID) }
    public var helperSequence: UInt32 { dg_ar_load_u32(base, DG_AR_HELPER_SEQUENCE) }
}

// MARK: - Reader

/// What one `read` delivered.
public struct AudioRingRead: Sendable, Equatable {
    /// Frames copied into the buffer (interleaved stereo, finite, clamped to -1...1).
    public var frames: Int
    /// Their sample rate.
    public var sampleRate: Int
    /// The writer's generation they belong to.
    public var generation: UInt64
    /// Frames that were overwritten before this reader got to them, and skipped.
    public var skippedFrames: Int
    /// True on the first read of a new generation (the writer began again, or this reader's
    /// first frames): a consumer that keeps state across reads (a resampler) starts it again.
    public var restarted: Bool
    /// The writer's `running` flag.
    public var writerRunning: Bool

    public static let nothing = AudioRingRead(frames: 0, sampleRate: 0, generation: 0, skippedFrames: 0, restarted: false, writerRunning: false)
}

/// Reads a ring that another process writes. Maps the file read-only and never reads outside
/// the mapping: the header is checked before anything is mapped (magic, version, header size,
/// channels, capacity a power of two in range, the file large enough), only that geometry is
/// used afterwards whatever the header says later, and the file's size is checked again before
/// every read (a file that shrank ends the reader with `shrank`). One thread reads; `status`
/// may be read from any thread.
///
/// What it copes with: a writer that begins again (a new generation: the reader starts at the
/// new frames), an overrun (a reader that fell behind by more than the ring holds skips to the
/// newest frames and counts what it skipped), frames overwritten while they were copied (dropped
/// and counted), a count that runs backwards or jumps (taken as the newest), a sample rate
/// outside 8000...384000 (nothing is read), samples that are not finite or beyond full scale
/// (0, and clamped to -1...1).
public final class AudioRingReader: @unchecked Sendable {
    public let path: String
    public let capacityFrames: Int
    private let descriptor: Int32
    private let base: UnsafeRawPointer
    private let frames: UnsafePointer<Float>
    private let mappedBytes: Int
    private let mask: Int
    private let maximumWrite: Int
    /// The inode of the file this reader has open, to notice a file put in its place.
    public let fileIdentity: (device: Int32, inode: UInt64)

    // The reading thread's own state.
    private var position: UInt64 = 0
    private var generation: UInt64?
    private var failure: AudioRingError?

    public init(path: String) throws(AudioRingError) {
        let (descriptor, bytes) = try openRing(path, writable: false)
        let geometry: RingGeometry
        do {
            geometry = try readHeader(descriptor, bytes: bytes)
        } catch {
            close(descriptor)
            throw error
        }
        guard let mapped = mmap(nil, geometry.neededBytes, PROT_READ, MAP_SHARED, descriptor, 0), mapped != MAP_FAILED else {
            let code = errno
            close(descriptor)
            throw .cannotMap(errno: code)
        }
        var info = stat()
        fstat(descriptor, &info)
        self.path = path
        self.descriptor = descriptor
        self.base = UnsafeRawPointer(mapped)
        self.frames = UnsafeRawPointer(mapped + AudioRingLayout.headerBytes).assumingMemoryBound(to: Float.self)
        self.mappedBytes = geometry.neededBytes
        self.capacityFrames = geometry.capacity
        self.mask = geometry.capacity - 1
        self.maximumWrite = geometry.maximumWrite
        self.fileIdentity = (info.st_dev, info.st_ino)
    }

    deinit {
        munmap(UnsafeMutableRawPointer(mutating: base), mappedBytes)
        close(descriptor)
    }

    /// Why this reader stopped reading for good (the file shrank), or nil.
    public var stopped: AudioRingError? { failure }

    /// Everything the header says now.
    public var status: AudioRingStatus {
        readStatus(base, capacity: capacityFrames)
    }

    /// True when the file is still as large as its capacity needs. A file that shrank under a
    /// mapping would fault on the next read of the lost pages.
    private func fileStillWhole() -> Bool {
        if failure != nil { return false }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return true }
        if Int(info.st_size) < mappedBytes {
            failure = .shrank(bytes: Int(info.st_size), needed: mappedBytes)
            return false
        }
        return true
    }

    /// The frames written since the last call, at most `maximumFrames`, interleaved stereo into
    /// `buffer` (room for `maximumFrames * 2` floats). The first call starts at the newest
    /// 1/30 s; a new generation starts at its beginning (or its newest 1/30 s when more than the
    /// ring holds was written before this reader saw it).
    public func read(into buffer: UnsafeMutablePointer<Float>, maximumFrames: Int) -> AudioRingRead {
        guard maximumFrames > 0, fileStillWhole() else { return .nothing }
        let currentGeneration = dg_ar_load_u64(base, DG_AR_GENERATION)
        guard currentGeneration != 0 else { return .nothing }
        let rate = Int(dg_ar_load_u32(base, DG_AR_SAMPLE_RATE))
        let running = dg_ar_load_u32(base, DG_AR_RUNNING) != 0
        guard AudioRingLayout.sampleRateRange.contains(rate) else { return .nothing }
        let written = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
        let safeSpan = UInt64(capacityFrames - maximumWrite)
        var restarted = false
        if generation != currentGeneration {
            restarted = true
            let startSpan = UInt64(max(1, rate / 30))
            if generation != nil, written <= safeSpan {
                position = 0                              // the writer began again: all of it is new
            } else {
                position = written > startSpan ? written - startSpan : 0
            }
            generation = currentGeneration
        }
        if written < position { position = written }      // a count that ran backwards
        var skipped = 0
        var available = written - position
        if available > safeSpan {
            // Overrun: the writer lapped this reader. Skip to the newest frames.
            skipped = Int(clamping: available - safeSpan)
            position = written - safeSpan
            available = safeSpan
        }
        var count = Int(min(available, UInt64(maximumFrames)))
        guard count > 0 else {
            return AudioRingRead(frames: 0, sampleRate: rate, generation: currentGeneration, skippedFrames: skipped,
                                 restarted: restarted, writerRunning: running)
        }
        copy(from: position, count: count, into: buffer)
        // Were any of them overwritten while they were copied? The writer may be filling the
        // slots of [after - capacity, after - capacity + maximumWrite) right now.
        dg_ar_fence()
        let after = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
        let afterGeneration = dg_ar_load_u64(base, DG_AR_GENERATION)
        guard afterGeneration == currentGeneration else {
            // The writer began again meanwhile: the next read starts with the new generation.
            return AudioRingRead(frames: 0, sampleRate: rate, generation: currentGeneration, skippedFrames: skipped,
                                 restarted: restarted, writerRunning: running)
        }
        let oldestIntact = after > safeSpan ? after - safeSpan : 0
        var lost = 0
        if position < oldestIntact {
            lost = Int(min(UInt64(count), oldestIntact - position))
            if lost < count {
                buffer.update(from: buffer + lost * 2, count: (count - lost) * 2)
            }
            count -= lost
            skipped += lost
        }
        position += UInt64(count + lost)
        sanitize(buffer, count: count * 2)
        return AudioRingRead(frames: count, sampleRate: rate, generation: currentGeneration, skippedFrames: skipped,
                             restarted: restarted, writerRunning: running)
    }

    /// The newest `count` frames (or fewer, when fewer were written), without moving this
    /// reader's position. For a level meter.
    public func readNewest(_ count: Int, into buffer: UnsafeMutablePointer<Float>) -> AudioRingRead {
        guard count > 0, fileStillWhole() else { return .nothing }
        let currentGeneration = dg_ar_load_u64(base, DG_AR_GENERATION)
        guard currentGeneration != 0 else { return .nothing }
        let rate = Int(dg_ar_load_u32(base, DG_AR_SAMPLE_RATE))
        let running = dg_ar_load_u32(base, DG_AR_RUNNING) != 0
        guard AudioRingLayout.sampleRateRange.contains(rate) else { return .nothing }
        let written = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
        let safeSpan = UInt64(capacityFrames - maximumWrite)
        var wanted = Int(min(UInt64(count), written, safeSpan))
        guard wanted > 0 else {
            return AudioRingRead(frames: 0, sampleRate: rate, generation: currentGeneration, skippedFrames: 0, restarted: false, writerRunning: running)
        }
        let start = written - UInt64(wanted)
        copy(from: start, count: wanted, into: buffer)
        dg_ar_fence()
        let after = dg_ar_load_u64(base, DG_AR_FRAMES_WRITTEN)
        guard dg_ar_load_u64(base, DG_AR_GENERATION) == currentGeneration else { return .nothing }
        let oldestIntact = after > safeSpan ? after - safeSpan : 0
        if start < oldestIntact {
            let lost = Int(min(UInt64(wanted), oldestIntact - start))
            if lost < wanted { buffer.update(from: buffer + lost * 2, count: (wanted - lost) * 2) }
            wanted -= lost
        }
        sanitize(buffer, count: wanted * 2)
        return AudioRingRead(frames: wanted, sampleRate: rate, generation: currentGeneration, skippedFrames: 0, restarted: false,
                             writerRunning: running)
    }

    private func copy(from start: UInt64, count: Int, into buffer: UnsafeMutablePointer<Float>) {
        let slot = Int(truncatingIfNeeded: start) & mask
        let first = min(count, capacityFrames - slot)
        buffer.update(from: frames + slot * 2, count: first * 2)
        if first < count {
            (buffer + first * 2).update(from: frames, count: (count - first) * 2)
        }
    }

    private func sanitize(_ buffer: UnsafeMutablePointer<Float>, count: Int) {
        for index in 0..<count {
            let value = buffer[index]
            buffer[index] = value.isFinite ? min(1, max(-1, value)) : 0
        }
    }
}
