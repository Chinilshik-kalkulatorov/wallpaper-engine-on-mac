import Foundation
import SceneHostAudio

/// The synthetic sources an agent that may not touch system sound takes instead
/// (`DRIFTGLASS_TEST_AUDIO`; docs/02-architecture.md, "Safety interlock for every test").
///
/// The text is read by SceneHostKit's `AudioTestSignal.parse`, the one parser that the viewer's
/// `--audio` and the `wm` host's `--audio-probe` use too, so that the same text means the same
/// sound everywhere: `off`, `tone:<Hz>[+<Hz>…][@<dBFS>]`, `sweep[@<dBFS>]`, `file:<path>`, each
/// sine (or the sweep) at −12 dBFS unless a level is given.
public enum SyntheticAudioSpec: Equatable, Sendable {
    /// No source at all (`source` `none`).
    case off
    /// Sines on both sides: each at `dBFS` (its peak amplitude), summed and clipped to ±1.
    case tone(frequencies: [Double], dBFS: Double)
    /// A sine that glides from 20 Hz to 20 kHz in 10 s on a logarithmic scale, and again, at
    /// `dBFS`.
    case sweep(dBFS: Double)
    /// A WAV file, looped.
    case file(path: String)

    public static let variable = "DRIFTGLASS_TEST_AUDIO"
    /// The level of a tone or the sweep without `@`: SceneHostKit's, −12 dBFS.
    public static let defaultDBFS = AudioTestSignal.defaultLevel

    /// `off`, `tone:<Hz>[+<Hz>…][@<dBFS>]`, `sweep[@<dBFS>]`, `file:<path of a WAV>`, read by
    /// `AudioTestSignal.parse`.
    public static func parse(_ text: String) -> Result<SyntheticAudioSpec, SyntheticAudioError> {
        let signal: AudioTestSignal
        do {
            signal = try AudioTestSignal.parse(text)
        } catch {
            return .failure(SyntheticAudioError("\(variable): \(error.description)"))
        }
        switch signal {
        case .off: return .success(.off)
        case .tones(let frequencies, let dBFS): return .success(.tone(frequencies: frequencies, dBFS: dBFS))
        case .sweep(let dBFS): return .success(.sweep(dBFS: dBFS))
        case .file(let path): return .success(.file(path: path))
        }
    }

    /// The name of the source in `state.audio.source`.
    public var sourceName: String {
        switch self {
        case .off: return AudioSourceKind.none.rawValue
        case .tone: return AudioSourceKind.testTone.rawValue
        case .sweep: return AudioSourceKind.testSweep.rawValue
        case .file: return AudioSourceKind.testFile.rawValue
        }
    }

    /// The generator for this source. Throws for a file that cannot be read, and for a tone at
    /// or above half the sample rate (it would fold back as another frequency).
    public func makeGenerator(sampleRate: Double = 48_000) throws -> any SignalGenerator {
        switch self {
        case .off: return SilenceGenerator()
        case .tone(let frequencies, let dBFS):
            if let high = frequencies.first(where: { $0 >= sampleRate / 2 }) {
                throw SyntheticAudioError("the tone of \(high) Hz is not below half the sample rate of \(Int(sampleRate)) Hz")
            }
            return ToneGenerator(frequencies: frequencies, amplitude: pow(10, dBFS / 20), sampleRate: sampleRate)
        case .sweep(let dBFS): return SweepGenerator(sampleRate: sampleRate, amplitude: pow(10, dBFS / 20))
        case .file(let path): return try WAVLoop(file: URL(fileURLWithPath: path), sampleRate: sampleRate)
        }
    }
}

public struct SyntheticAudioError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Where the sound of an agent comes from (`state.audio.source`).
public enum AudioSourceKind: String, Codable, Sendable {
    case system
    case testTone = "test-tone"
    case testSweep = "test-sweep"
    case testFile = "test-file"
    case none
}

/// Makes interleaved stereo frames, one call after the other.
public protocol SignalGenerator: AnyObject {
    /// True when the left and right sides are one channel.
    var isMono: Bool { get }
    func render(into buffer: UnsafeMutablePointer<Float>, frames: Int)
}

public final class SilenceGenerator: SignalGenerator {
    public init() {}
    public var isMono: Bool { false }
    public func render(into buffer: UnsafeMutablePointer<Float>, frames: Int) {
        buffer.update(repeating: 0, count: frames * 2)
    }
}

/// Sines of fixed frequencies, the same on both sides (or, with `left`/`right`, on one side).
public final class ToneGenerator: SignalGenerator {
    public let frequencies: [Double]
    public let amplitude: Double
    public let sampleRate: Double
    /// Which sides carry the tone.
    public let left: Bool
    public let right: Bool
    private var phases: [Double]

    public init(frequencies: [Double], amplitude: Double, sampleRate: Double, left: Bool = true, right: Bool = true) {
        self.frequencies = frequencies
        self.amplitude = amplitude
        self.sampleRate = sampleRate
        self.left = left
        self.right = right
        phases = Array(repeating: 0, count: frequencies.count)
    }

    public var isMono: Bool { false }

    public func render(into buffer: UnsafeMutablePointer<Float>, frames: Int) {
        let steps = frequencies.map { 2 * Double.pi * $0 / sampleRate }
        for frame in 0..<frames {
            var sum = 0.0
            for index in phases.indices {
                sum += sin(phases[index])
                phases[index] += steps[index]
                if phases[index] > 2 * Double.pi { phases[index] -= 2 * Double.pi }
            }
            let value = Float(min(1, max(-1, sum * amplitude)))
            buffer[frame * 2] = left ? value : 0
            buffer[frame * 2 + 1] = right ? value : 0
        }
    }
}

/// A sine from 20 Hz to 20 kHz in `seconds`, exponential in frequency, at `amplitude` (−12 dBFS
/// unless given), again and again.
public final class SweepGenerator: SignalGenerator {
    public let sampleRate: Double
    public let seconds: Double
    public let amplitude: Double
    public let low = 20.0, high = 20_000.0
    private var phase = 0.0
    private var position = 0

    public init(sampleRate: Double, seconds: Double = 10, amplitude: Double = pow(10, SyntheticAudioSpec.defaultDBFS / 20)) {
        self.sampleRate = sampleRate
        self.seconds = seconds
        self.amplitude = amplitude
    }

    public var isMono: Bool { false }

    public func render(into buffer: UnsafeMutablePointer<Float>, frames: Int) {
        let length = Int(seconds * sampleRate)
        for frame in 0..<frames {
            let t = Double(position) / Double(length)
            let frequency = low * pow(high / low, t)
            phase += 2 * Double.pi * frequency / sampleRate
            if phase > 2 * Double.pi { phase -= 2 * Double.pi }
            let value = Float(sin(phase) * amplitude)
            buffer[frame * 2] = value
            buffer[frame * 2 + 1] = value
            position += 1
            if position >= length { position = 0 }
        }
    }
}

/// A WAV file brought to the stream's rate (linear interpolation) and played in a loop.
public final class WAVLoop: SignalGenerator {
    public let frames: [Float]
    public let isMono: Bool
    private var position = 0

    public init(file: URL, sampleRate: Double) throws {
        let wav = try WAVFile(contentsOf: file)
        let converted = wav.resampled(to: sampleRate)
        guard converted.count >= 2 else { throw SyntheticAudioError("\(file.path) holds no sound") }
        frames = converted
        isMono = wav.channels == 1
    }

    public func render(into buffer: UnsafeMutablePointer<Float>, frames count: Int) {
        let total = frames.count / 2
        for frame in 0..<count {
            buffer[frame * 2] = frames[position * 2]
            buffer[frame * 2 + 1] = frames[position * 2 + 1]
            position += 1
            if position >= total { position = 0 }
        }
    }
}

/// A RIFF WAVE file: PCM of 8, 16, 24 or 32 bits, or IEEE float of 32 or 64 bits (also inside
/// `WAVE_FORMAT_EXTENSIBLE`), any number of channels (the first two are used; one channel goes
/// to both sides). At most ten minutes.
public struct WAVFile: Sendable {
    public let sampleRate: Double
    public let channels: Int
    /// Interleaved stereo frames at the file's own rate.
    public let stereoFrames: [Float]

    public init(contentsOf url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SyntheticAudioError("cannot read \(url.path): \(error.localizedDescription)")
        }
        try self.init(data: data, name: url.path)
    }

    public init(data: Data, name: String = "the WAV file") throws {
        let bytes = [UInt8](data)
        func fail(_ text: String) -> SyntheticAudioError { SyntheticAudioError("\(name): \(text)") }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WAVE".utf8) else {
            throw fail("not a RIFF WAVE file")
        }
        var format: (tag: Int, channels: Int, rate: Int, bits: Int)?
        var payload: Range<Int>?
        var offset = 12
        while offset + 8 <= bytes.count {
            let size = u32(offset + 4)
            let body = offset + 8
            let end = min(bytes.count, body + size)
            if bytes[offset..<(offset + 4)].elementsEqual("fmt ".utf8), end - body >= 16 {
                var tag = u16(body)
                if tag == 0xFFFE, end - body >= 26 { tag = u16(body + 24) }
                format = (tag, u16(body + 2), u32(body + 4), u16(body + 14))
            } else if bytes[offset..<(offset + 4)].elementsEqual("data".utf8) {
                payload = body..<end
            }
            offset = body + size + (size & 1)
        }
        guard let format else { throw fail("no fmt chunk") }
        guard let payload else { throw fail("no data chunk") }
        guard format.channels >= 1, format.channels <= 32, format.rate >= 1000, format.rate <= 768_000 else {
            throw fail("\(format.channels) channels at \(format.rate) Hz is not usable")
        }
        let width: Int
        switch (format.tag, format.bits) {
        case (1, 8), (1, 16), (1, 24), (1, 32), (3, 32), (3, 64): width = format.bits / 8
        default: throw fail("format \(format.tag) with \(format.bits) bits is not read (PCM 8/16/24/32 or float 32/64)")
        }
        let frameBytes = width * format.channels
        let count = payload.count / frameBytes
        guard count > 0 else { throw fail("the data chunk is empty") }
        guard count <= format.rate * 600 else { throw fail("longer than ten minutes") }
        func sample(_ at: Int) -> Float {
            switch (format.tag, width) {
            case (1, 1): return (Float(bytes[at]) - 128) / 128
            case (1, 2): return Float(Int16(bitPattern: UInt16(u16(at)))) / 32768
            case (1, 3):
                let raw = Int32(bitPattern: UInt32(bytes[at]) << 8 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 24)
                return Float(raw >> 8) / 8_388_608
            case (1, 4): return Float(Int32(bitPattern: UInt32(u32(at)))) / 2_147_483_648
            case (3, 4): return Float(bitPattern: UInt32(u32(at)))
            default:
                let low = UInt64(UInt32(u32(at))), high = UInt64(UInt32(u32(at + 4)))
                return Float(Double(bitPattern: low | high << 32))
            }
        }
        var frames = [Float](repeating: 0, count: count * 2)
        for frame in 0..<count {
            let base = payload.lowerBound + frame * frameBytes
            let left = sample(base)
            let right = format.channels > 1 ? sample(base + width) : left
            frames[frame * 2] = left.isFinite ? min(1, max(-1, left)) : 0
            frames[frame * 2 + 1] = right.isFinite ? min(1, max(-1, right)) : 0
        }
        sampleRate = Double(format.rate)
        channels = format.channels
        stereoFrames = frames
    }

    /// The frames at another rate, by linear interpolation.
    public func resampled(to rate: Double) -> [Float] {
        guard rate != sampleRate else { return stereoFrames }
        let source = stereoFrames.count / 2
        let count = max(1, Int((Double(source) * rate / sampleRate).rounded()))
        var out = [Float](repeating: 0, count: count * 2)
        let step = sampleRate / rate
        for frame in 0..<count {
            let position = Double(frame) * step
            let index = min(source - 1, Int(position))
            let next = min(source - 1, index + 1)
            let fraction = Float(position - Double(index))
            for side in 0..<2 {
                let a = stereoFrames[index * 2 + side], b = stereoFrames[next * 2 + side]
                out[frame * 2 + side] = a + (b - a) * fraction
            }
        }
        return out
    }
}

/// Writes a generator's frames into a sink at real time, from a thread of its own: every 10 ms
/// the frames that are due by the clock (at most 0.2 s at once, after a stall). This is how an
/// agent that may not touch system sound fills the same sink the helper would.
public final class RealTimeWriter: @unchecked Sendable {
    public let sampleRate: Double
    private let generator: any SignalGenerator
    private let sink: any PCMSink
    private let queue = DispatchQueue(label: "driftglass.audio.synthetic", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var started: TimeInterval = 0
    private var written: Int = 0
    private var scratch: [Float]
    private static let chunk = 4800

    public init(generator: any SignalGenerator, sink: any PCMSink, sampleRate: Double = 48_000) {
        self.generator = generator
        self.sink = sink
        self.sampleRate = sampleRate
        scratch = [Float](repeating: 0, count: Self.chunk * 2)
    }

    public var isRunning: Bool { queue.sync { timer != nil } }

    public func start() {
        queue.sync {
            guard timer == nil else { return }
            sink.begin(PCMFormat(sampleRate: sampleRate, sourceChannels: generator.isMono ? 1 : 2))
            started = ProcessInfo.processInfo.systemUptime
            written = 0
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    public func stop() {
        queue.sync {
            guard let timer else { return }
            timer.cancel()
            self.timer = nil
            sink.end()
        }
    }

    private func tick() {
        let due = Int(((ProcessInfo.processInfo.systemUptime - started) * sampleRate).rounded(.down))
        var missing = due - written
        if missing > Int(sampleRate * 0.2) {
            // A stall (the machine slept, the queue was starved): skip ahead instead of a flood.
            written = due - Int(sampleRate * 0.2)
            missing = Int(sampleRate * 0.2)
        }
        while missing > 0 {
            let count = min(missing, Self.chunk)
            scratch.withUnsafeMutableBufferPointer { buffer in
                generator.render(into: buffer.baseAddress!, frames: count)
                sink.write(buffer.baseAddress!, count: count)
            }
            written += count
            missing -= count
        }
    }

    deinit {
        timer?.cancel()
    }
}
