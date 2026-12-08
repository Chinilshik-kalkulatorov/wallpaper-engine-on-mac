import Foundation
import SceneHostAudio

// The shared ring of SceneHostKit in use (docs/02-architecture.md, "The ring"; the layout is in
// Packages/SceneHostKit/README.md, "The audio ring"): `<run-time directory>/audio/pcm.ring`, made
// by the agent, written by one writer at a time (the audio helper for system sound, the agent
// itself for a synthetic source), read by the agent's analysis and by every scene host.

/// The ring as a `PCMSink`: what the helper's capture and the agent's synthetic writer write
/// into. Keeps the mapped file alive for as long as it is used.
public final class RingSink: PCMSink, @unchecked Sendable {
    public let file: AudioRingFile
    private let writer: AudioRingWriter

    public init(file: AudioRingFile) {
        self.file = file
        writer = file.writer
    }

    /// A new generation at the stream's rate: every reader starts again with it.
    public func begin(_ format: PCMFormat) {
        writer.begin(sampleRate: Int(format.sampleRate.rounded()))
    }

    /// Real-time safe: a copy into the mapping and two atomic stores (`AudioRingWriter`).
    public func write(_ frames: UnsafePointer<Float>, count: Int) {
        writer.write(stereo: frames, frames: count)
    }

    public func end() {
        writer.end()
    }
}

/// What a `HelperPhase` is in the ring header, and back.
public enum RingWords {
    public static func state(_ phase: HelperPhase) -> AudioRingHelperState {
        switch phase {
        case .starting, .idle, .requesting: return .idle
        case .capturing: return .capturing
        case .failed: return .failed
        case .ended: return .notRunning
        }
    }

    public static func permission(_ permission: AudioPermission) -> AudioRingPermission {
        switch permission {
        case .granted: return .granted
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        case .unknown: return .unknown
        }
    }

    public static func permission(_ permission: AudioRingPermission) -> AudioPermission {
        switch permission {
        case .granted: return .granted
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        case .unknown: return .unknown
        }
    }

    /// The ring's `error_code`: the OSStatus Core Audio answered, -1 for a failure that has
    /// none (the permission, the stall limit), 0 for none.
    public static func errorCode(_ report: HelperReport) -> Int32 {
        if let status = report.osStatus, status != 0 { return status }
        return report.errorCode == nil ? 0 : -1
    }
}

/// The link between the agent and its helper through the ring header and the JSON files next
/// to it (docs/02-architecture.md, "Agent and helper": "Control and state pass through the ring
/// header ... and a small JSON status file next to the ring for the words").
///
/// - the agent sets the ring's `wanted` flag; `helper-control.json` carries what the header has
///   no field for (`quit`, the scene hosts to leave out, the agent's pid);
/// - the helper sets the ring's `helper_state`, `permission`, `error_code` and `helper_pid`;
///   `helper-status.json` carries the words (the error text, the rate, the counters).
///
/// What the header says wins over the files: the helper reads `wanted` from the header, and the
/// agent takes the state and the permission from the header when it names the same helper as
/// the file. Without a ring (it could not be opened) the files alone carry everything, as in the
/// first stage.
public final class RingHelperLink: HelperSideLink, AgentSideLink {
    public let files: FileHelperLink
    public let mode: HelperMode
    /// The ring, or nil when it could not be made or opened.
    public let ring: AudioRingFile?

    public init(files: AudioFiles, ring: AudioRingFile?, mode: HelperMode = .capture) {
        self.files = FileHelperLink(files: files, mode: mode)
        self.ring = ring
        self.mode = mode
    }

    // MARK: Helper side

    public func readControl() -> HelperControl? {
        var control = files.readControl()
        if let ring, var known = control {
            known.wanted = ring.control.wanted
            control = known
        }
        return control
    }

    public func publish(_ report: HelperReport) {
        files.publish(report)
        // A permission request has its own file and leaves the capture's fields alone.
        guard mode == .capture, let ring else { return }
        ring.control.setHelper(state: RingWords.state(report.phase), permission: RingWords.permission(report.permission),
                               errorCode: RingWords.errorCode(report), pid: report.phase == .ended ? 0 : report.pid)
    }

    // MARK: Agent side

    public func writeControl(_ control: HelperControl) throws {
        try files.writeControl(control)
        guard let ring else { return }
        let wanted = control.wanted && !control.quit
        if ring.control.wanted != wanted { ring.control.setWanted(wanted) }
    }

    public func readReport() -> HelperReport? {
        guard var report = files.readReport() else { return nil }
        // The header is newer than the file whenever the helper changed its state between two
        // reports; it counts when it names the same process.
        if let ring, ring.control.helperSequence > 0 {
            let control = ring.control
            if control.helperPID == report.pid, report.phase != .ended, let state = control.helperState {
                switch state {
                case .idle: if report.phase != .starting { report.phase = .idle }
                case .capturing: report.phase = .capturing
                case .failed: report.phase = .failed
                case .notRunning: report.phase = .ended
                }
                if let permission = control.permission, permission != .unknown {
                    report.permission = RingWords.permission(permission)
                }
            }
        }
        return report
    }

    public func readPermissionReport() -> HelperReport? { files.readPermissionReport() }

    public func removePermissionReport() { files.removePermissionReport() }
}

/// The agent's reader of the ring for its own analysis: whole blocks of `blockFrames`, the newest
/// first when it fell behind, a new start whenever the writer began a new generation.
public final class RingBlockReader {
    public let reader: AudioRingReader
    private var pending: [Float]
    private var pendingFrames = 0
    private var scratch: [Float]
    public private(set) var sampleRate: Int = 0
    public private(set) var generation: UInt64 = 0
    /// Frames read since it was made.
    public private(set) var framesRead: UInt64 = 0
    /// Frames it skipped because it fell behind (the ring's own count, and whole blocks it
    /// dropped for newer ones).
    public private(set) var framesSkipped: UInt64 = 0

    static let scratchFrames = 4096

    public init(path: String) throws {
        do {
            reader = try AudioRingReader(path: path)
        } catch {
            throw SyntheticAudioError("the audio ring \(path) cannot be read: \(error)")
        }
        pending = []
        scratch = [Float](repeating: 0, count: Self.scratchFrames * 2)
    }

    /// Everything the header says now.
    public var status: AudioRingStatus { reader.status }

    /// Reads what is new and returns the newest whole block of `blockFrames(rate)` frames, if
    /// one was completed, with its rate. Older complete blocks are dropped (the analysis wants
    /// the newest sound; a page gets at most 30 spectra a second anyway).
    public func nextBlock(blockFrames: (Int) -> Int) -> (frames: [Float], sampleRate: Int)? {
        var newest: [Float]?
        var rate = sampleRate
        while true {
            let read = scratch.withUnsafeMutableBufferPointer { reader.read(into: $0.baseAddress!, maximumFrames: Self.scratchFrames) }
            framesSkipped += UInt64(read.skippedFrames)
            if read.restarted || (read.sampleRate != 0 && read.sampleRate != sampleRate) || read.generation != generation && read.generation != 0 {
                pendingFrames = 0
                pending.removeAll(keepingCapacity: true)
                if read.sampleRate != 0 { sampleRate = read.sampleRate }
                generation = read.generation
                rate = sampleRate
            }
            guard read.frames > 0, sampleRate > 0 else { break }
            framesRead += UInt64(read.frames)
            let size = blockFrames(sampleRate)
            pending.append(contentsOf: scratch[0..<(read.frames * 2)])
            pendingFrames += read.frames
            while pendingFrames >= size {
                if newest != nil { framesSkipped += UInt64(size) }
                newest = Array(pending[0..<(size * 2)])
                pending.removeFirst(size * 2)
                pendingFrames -= size
            }
            if read.frames < Self.scratchFrames { break }
        }
        guard let newest else { return nil }
        return (newest, rate)
    }
}
