import Darwin
import Foundation

/// A synthetic sound source, as `DRIFTGLASS_TEST_AUDIO` and the hosts' tools name it:
///
/// | Text | Sound |
/// |---|---|
/// | `off` | silence (no source) |
/// | `tone:<Hz>[+<Hz>...][@<dBFS>]` | sines of these frequencies, each at that level (default −12 dBFS), the same on left and right, phase 0 at the start |
/// | `sweep[@<dBFS>]` | one sine gliding exponentially from 20 Hz to 20 kHz in 10 s, then again from 20 Hz (phase continuous), at that level (default −12 dBFS), the same on both sides |
/// | `file:<path of a WAV>` | the file, looped; mono is copied to both sides; another sample rate is resampled linearly |
///
/// Up to 16 tones; a frequency must lie above 0 and below half the sample rate; a level lies
/// between −120 and 0 dBFS. Written for Driftglass.
public enum AudioTestSignal: Sendable, Equatable {
    case off
    case tones(frequencies: [Double], dBFS: Double)
    case sweep(dBFS: Double)
    case file(path: String)

    public static let defaultLevel: Double = -12
    public static let sweepStart: Double = 20
    public static let sweepEnd: Double = 20_000
    public static let sweepSeconds: Double = 10

    public struct ParseError: Error, CustomStringConvertible, Equatable, Sendable {
        public var description: String
    }

    public static func parse(_ text: String) throws(ParseError) -> AudioTestSignal {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed == "off" { return .off }
        if trimmed.hasPrefix("file:") {
            let path = String(trimmed.dropFirst(5))
            guard path.hasPrefix("/") else { throw ParseError(description: "file: needs an absolute path of a WAV file") }
            return .file(path: path)
        }
        func level(_ part: Substring?) throws(ParseError) -> Double {
            guard let part else { return defaultLevel }
            guard let value = Double(part), value.isFinite, value >= -120, value <= 0 else {
                throw ParseError(description: "the level \"\(part)\" is not a number of dBFS between -120 and 0")
            }
            return value
        }
        let pieces = trimmed.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let head = pieces[0]
        let levelText = pieces.count == 2 ? pieces[1] : nil
        if head == "sweep" { return .sweep(dBFS: try level(levelText)) }
        guard head.hasPrefix("tone:") else {
            throw ParseError(description: "\"\(text)\" is none of off, tone:<Hz>[+<Hz>...][@<dBFS>], sweep[@<dBFS>], file:<path>")
        }
        let list = head.dropFirst(5).split(separator: "+", omittingEmptySubsequences: false)
        guard !list.isEmpty, list.count <= 16 else { throw ParseError(description: "tone: takes 1 to 16 frequencies") }
        var frequencies: [Double] = []
        for item in list {
            guard let value = Double(item), value.isFinite, value > 0, value < 192_000 else {
                throw ParseError(description: "the frequency \"\(item)\" is not a number of Hz above 0")
            }
            frequencies.append(value)
        }
        return .tones(frequencies: frequencies, dBFS: try level(levelText))
    }

    /// The word of the agent's status (`state.audio.source`) for a test source.
    public var sourceWord: String {
        switch self {
        case .off: return "none"
        case .tones: return "test-tone"
        case .sweep: return "test-sweep"
        case .file: return "test-file"
        }
    }

    /// The amplitude of one sine at this level: 10^(dBFS / 20).
    public static func amplitude(dBFS: Double) -> Double {
        pow(10, dBFS / 20)
    }
}

/// Renders an `AudioTestSignal` as interleaved stereo frames, block after block, phase
/// continuous. Not for a real-time thread (a file is read when it is made).
public final class AudioTestSource: @unchecked Sendable {
    public let signal: AudioTestSignal
    public let sampleRate: Int
    private var phases: [Double]
    private var sweepTime: Double = 0
    private var sweepPhase: Double = 0
    private var fileSamples: [Float] = []
    private var filePosition = 0

    public init(signal: AudioTestSignal, sampleRate: Int) throws(AudioTestSignal.ParseError) {
        guard (8000...384_000).contains(sampleRate) else { throw .init(description: "the sample rate \(sampleRate) is outside 8000...384000") }
        self.signal = signal
        self.sampleRate = sampleRate
        switch signal {
        case .tones(let frequencies, _):
            for frequency in frequencies where frequency >= Double(sampleRate) / 2 {
                throw .init(description: "the frequency \(frequency) Hz is not below half the sample rate of \(sampleRate) Hz")
            }
            phases = Array(repeating: 0, count: frequencies.count)
        case .file(let path):
            phases = []
            let wave: WAVSound
            do {
                wave = try WAVSound.read(path: path)
            } catch {
                throw .init(description: "\(error)")
            }
            fileSamples = wave.stereo(at: sampleRate)
            guard !fileSamples.isEmpty else { throw .init(description: "the WAV file holds no frames: \(path)") }
        default:
            phases = []
        }
    }

    /// Writes `frames` frames into `buffer` (room for `frames * 2` floats).
    public func render(into buffer: UnsafeMutablePointer<Float>, frames: Int) {
        let rate = Double(sampleRate)
        switch signal {
        case .off:
            buffer.update(repeating: 0, count: frames * 2)
        case .tones(let frequencies, let level):
            let amplitude = AudioTestSignal.amplitude(dBFS: level)
            for frame in 0..<frames {
                var value = 0.0
                for index in frequencies.indices {
                    value += sin(phases[index]) * amplitude
                    phases[index] += 2 * Double.pi * frequencies[index] / rate
                    if phases[index] > 2 * Double.pi { phases[index] -= 2 * Double.pi }
                }
                buffer[frame * 2] = Float(value)
                buffer[frame * 2 + 1] = Float(value)
            }
        case .sweep(let level):
            let amplitude = AudioTestSignal.amplitude(dBFS: level)
            let ratio = AudioTestSignal.sweepEnd / AudioTestSignal.sweepStart
            for frame in 0..<frames {
                let frequency = AudioTestSignal.sweepStart * pow(ratio, sweepTime / AudioTestSignal.sweepSeconds)
                let value = Float(sin(sweepPhase) * amplitude)
                buffer[frame * 2] = value
                buffer[frame * 2 + 1] = value
                sweepPhase += 2 * Double.pi * min(frequency, rate / 2 - 1) / rate
                if sweepPhase > 2 * Double.pi { sweepPhase -= 2 * Double.pi }
                sweepTime += 1 / rate
                if sweepTime >= AudioTestSignal.sweepSeconds { sweepTime -= AudioTestSignal.sweepSeconds }
            }
        case .file:
            let total = fileSamples.count / 2
            for frame in 0..<frames {
                buffer[frame * 2] = fileSamples[filePosition * 2]
                buffer[frame * 2 + 1] = fileSamples[filePosition * 2 + 1]
                filePosition += 1
                if filePosition >= total { filePosition = 0 }
            }
        }
    }
}

/// A WAV file read whole: PCM 8, 16, 24 or 32 bits, or 32- and 64-bit float; 1 to 8 channels;
/// at most 64 MiB of frames. Every size in the file is checked against the file.
public struct WAVSound: Sendable {
    public var sampleRate: Int
    public var channels: Int
    /// Interleaved, `channels` per frame, -1...1.
    public var samples: [Float]

    public struct ReadError: Error, CustomStringConvertible {
        public var description: String
    }

    public static let largestFile = 64 << 20

    public static func read(path: String) throws(ReadError) -> WAVSound {
        guard let handle = FileHandle(forReadingAtPath: path) else { throw ReadError(description: "the WAV file cannot be opened: \(path)") }
        defer { try? handle.close() }
        let data: Data
        do {
            data = try handle.read(upToCount: largestFile + 1) ?? Data()
        } catch {
            throw ReadError(description: "the WAV file cannot be read: \(path)")
        }
        guard data.count <= largestFile else { throw ReadError(description: "the WAV file is larger than \(largestFile >> 20) MiB: \(path)") }
        return try parse(data, name: path)
    }

    public static func parse(_ data: Data, name: String = "WAV") throws(ReadError) -> WAVSound {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else {
            throw ReadError(description: "not a RIFF WAVE file: \(name)")
        }
        var offset = 12
        var format: (tag: Int, channels: Int, rate: Int, bits: Int)?
        var dataRange: Range<Int>?
        while offset + 8 <= bytes.count {
            let size = u32(offset + 4)
            let start = offset + 8
            let end = min(bytes.count, start + size)
            if bytes[offset..<offset + 4].elementsEqual("fmt ".utf8) {
                guard end - start >= 16 else { throw ReadError(description: "the fmt chunk is too short: \(name)") }
                var tag = u16(start)
                if tag == 0xFFFE, end - start >= 26 { tag = u16(start + 24) }   // WAVE_FORMAT_EXTENSIBLE: the sub-format
                format = (tag, u16(start + 2), u32(start + 4), u16(start + 14))
            } else if bytes[offset..<offset + 4].elementsEqual("data".utf8) {
                dataRange = start..<end
            }
            offset = start + size + (size & 1)
            if offset < start { break }
        }
        guard let format else { throw ReadError(description: "no fmt chunk: \(name)") }
        guard let dataRange else { throw ReadError(description: "no data chunk: \(name)") }
        guard (1...8).contains(format.channels) else { throw ReadError(description: "\(format.channels) channels: \(name)") }
        guard (8000...384_000).contains(format.rate) else { throw ReadError(description: "a sample rate of \(format.rate) Hz: \(name)") }
        let width = format.bits / 8
        let isFloat = format.tag == 3
        guard (format.tag == 1 && [1, 2, 3, 4].contains(width)) || (isFloat && [4, 8].contains(width)), format.bits % 8 == 0 else {
            throw ReadError(description: "format \(format.tag) with \(format.bits) bits is not read: \(name)")
        }
        let frameBytes = width * format.channels
        let frames = dataRange.count / frameBytes
        var samples = [Float](repeating: 0, count: frames * format.channels)
        for index in 0..<(frames * format.channels) {
            let at = dataRange.lowerBound + index * width
            var value: Double
            switch (isFloat, width) {
            case (true, 4): value = Double(Float(bitPattern: UInt32(u32(at))))
            case (true, _): value = Double(bitPattern: UInt64(u32(at)) | UInt64(u32(at + 4)) << 32)
            case (false, 1): value = (Double(bytes[at]) - 128) / 128
            case (false, 2): value = Double(Int16(truncatingIfNeeded: u16(at))) / 32768
            case (false, 3):
                let raw = UInt32(bytes[at]) << 8 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 24
                value = Double(Int32(bitPattern: raw) >> 8) / 8_388_608
            default: value = Double(Int32(truncatingIfNeeded: u32(at))) / 2_147_483_648
            }
            samples[index] = value.isFinite ? Float(min(1, max(-1, value))) : 0
        }
        return WAVSound(sampleRate: format.rate, channels: format.channels, samples: samples)
    }

    /// Interleaved stereo at `rate`: mono copied to both sides, more channels than two cut to
    /// the first two, another rate resampled linearly.
    public func stereo(at rate: Int) -> [Float] {
        let frames = samples.count / max(1, channels)
        var stereo = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let left = samples[frame * channels]
            stereo[frame * 2] = left
            stereo[frame * 2 + 1] = channels >= 2 ? samples[frame * channels + 1] : left
        }
        guard rate != sampleRate, frames > 1 else { return stereo }
        let outFrames = Int(Double(frames) * Double(rate) / Double(sampleRate))
        var out = [Float](repeating: 0, count: outFrames * 2)
        let step = Double(sampleRate) / Double(rate)
        for frame in 0..<outFrames {
            let place = Double(frame) * step
            let index = min(frames - 2, Int(place))
            let fraction = Float(place - Double(index))
            for side in 0..<2 {
                let a = stereo[index * 2 + side], b = stereo[(index + 1) * 2 + side]
                out[frame * 2 + side] = a + (b - a) * fraction
            }
        }
        return out
    }
}

/// Linear resampling of an interleaved stereo stream, block after block, with no gap between
/// blocks. For a source whose rate differs from what a consumer needs (the engine of the wm host
/// analyses 48 kHz only). Linear interpolation has no filter: a rate above the target folds what
/// lies above the target's half rate back down (a few percent of energy for music at 96 kHz).
public final class AudioLinearResampler: @unchecked Sendable {
    public let targetRate: Int
    public private(set) var sourceRate: Int = 0
    private var previous: (Float, Float) = (0, 0)
    private var place: Double = 0
    private var started = false
    private var output: UnsafeMutablePointer<Float>
    private var outputCapacity: Int

    public init(targetRate: Int, maximumInputFrames: Int) {
        self.targetRate = targetRate
        // The largest ratio is from the lowest rate a ring may have (8000 Hz).
        let lowest = Double(AudioRingLayout.sampleRateRange.lowerBound)
        outputCapacity = Int((Double(maximumInputFrames) * Double(targetRate) / lowest).rounded(.up)) + 64
        output = .allocate(capacity: outputCapacity * 2)
    }

    deinit { output.deallocate() }

    /// Forgets the stream (a new generation of the ring).
    public func reset() {
        started = false
        place = 0
    }

    /// Resamples `frames` frames at `rate` and returns the output (valid until the next call).
    public func process(_ input: UnsafePointer<Float>, frames: Int, rate: Int) -> (samples: UnsafePointer<Float>, frames: Int) {
        guard frames > 0, rate > 0 else { return (UnsafePointer(output), 0) }
        if rate != sourceRate { sourceRate = rate; reset() }
        if rate == targetRate { return (input, frames) }
        if !started {
            previous = (input[0], input[1])
            place = 0
            started = true
        }
        let step = Double(rate) / Double(targetRate)
        var count = 0
        // `place` counts from the previous block's last frame (index -1) to this block's frames.
        while count < outputCapacity {
            let position = place - 1     // in this block's frames; -1 is `previous`
            let index = Int(floor(position))
            guard index + 1 < frames else { break }
            let fraction = Float(position - Double(index))
            let a: (Float, Float) = index < 0 ? previous : (input[index * 2], input[index * 2 + 1])
            let b: (Float, Float) = (input[(index + 1) * 2], input[(index + 1) * 2 + 1])
            output[count * 2] = a.0 + (b.0 - a.0) * fraction
            output[count * 2 + 1] = a.1 + (b.1 - a.1) * fraction
            count += 1
            place += step
        }
        place -= Double(frames)
        previous = (input[(frames - 1) * 2], input[(frames - 1) * 2 + 1])
        return (UnsafePointer(output), count)
    }
}

/// Writes a synthetic source into a ring at real speed (every 5 ms the frames that are due), on
/// a thread of its own. For tests and tools; the agent's own synthetic source may use it too.
public final class AudioRingPump: @unchecked Sendable {
    private let file: AudioRingFile
    private let source: AudioTestSource
    private let queue = DispatchQueue(label: "dev.driftglass.audio.pump", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var startedAt: Double = 0
    private var written: Int64 = 0
    private let block: UnsafeMutablePointer<Float>
    private static let blockFrames = 4096

    public init(file: AudioRingFile, source: AudioTestSource) {
        self.file = file
        self.source = source
        block = .allocate(capacity: Self.blockFrames * 2)
    }

    deinit {
        timer?.cancel()
        block.deallocate()
    }

    /// Begins a new generation at the source's rate and writes from now on.
    public func start() {
        queue.sync {
            guard timer == nil else { return }
            file.writer.begin(sampleRate: source.sampleRate)
            startedAt = ProcessMetricsClock.now()
            written = 0
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: 0.005, leeway: .milliseconds(1))
            source.setEventHandler { [weak self] in self?.pump() }
            timer = source
            source.resume()
        }
    }

    /// Stops writing; the writer's `running` goes to 0.
    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            file.writer.end()
        }
    }

    public var framesWritten: Int64 { queue.sync { written } }

    private func pump() {
        let due = Int64((ProcessMetricsClock.now() - startedAt) * Double(source.sampleRate))
        var missing = Int(max(0, due - written))
        // After a stall, at most what the ring holds: older frames would be overwritten anyway.
        if missing > file.capacityFrames { written += Int64(missing - file.capacityFrames); missing = file.capacityFrames }
        let writer = file.writer
        while missing > 0 {
            let count = min(missing, Self.blockFrames)
            source.render(into: block, frames: count)
            writer.write(stereo: block, frames: count)
            written += Int64(count)
            missing -= count
        }
    }
}
