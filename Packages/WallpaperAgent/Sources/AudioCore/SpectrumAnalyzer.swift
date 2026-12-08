import Accelerate
import Foundation

/// One analysis of one block of sound: Wallpaper Engine's numbers (docs/02-architecture.md,
/// "Agent: audio response", "Analysis").
public struct AudioSpectrum: Equatable, Sendable {
    /// 64 levels each, lowest frequency first: 0 at −48 dBFS or below, about 1 for a full-scale
    /// sine, occasionally a little above 1.
    public var left: [Float]
    public var right: [Float]
    /// The energies the levels were made from (squared amplitudes summed over each band's
    /// bins), kept for the coarser forms.
    public var leftEnergy: [Float]
    public var rightEnergy: [Float]
    /// True when left and right came from two channels of the source.
    public var stereo: Bool

    public static let bands = 64

    public static let silent = AudioSpectrum(left: Array(repeating: 0, count: bands), right: Array(repeating: 0, count: bands),
                                             leftEnergy: Array(repeating: 0, count: bands),
                                             rightEnergy: Array(repeating: 0, count: bands), stereo: true)

    public init(left: [Float], right: [Float], leftEnergy: [Float], rightEnergy: [Float], stereo: Bool) {
        self.left = left
        self.right = right
        self.leftEnergy = leftEnergy
        self.rightEnergy = rightEnergy
        self.stereo = stereo
    }

    /// The largest band of both sides.
    public var peak: Float { max(left.max() ?? 0, right.max() ?? 0) }

    /// What a web page's listener gets: left bands 0–63, right 64–127, clamped to 0…1.
    public var web128: [Float] {
        (left + right).map { min(1, max(0, $0.isFinite ? $0 : 0)) }
    }

    /// The 32- or 16-band form of one side (`count` 64, 32 or 16): neighbouring bands merged
    /// by their energy, so the coarse form covers the same frequencies.
    public func levels(_ count: Int, right side: Bool = false) -> [Float] {
        let energy = side ? rightEnergy : leftEnergy
        guard count > 0, AudioSpectrum.bands % count == 0 else { return [] }
        let group = AudioSpectrum.bands / count
        return (0..<count).map { band in
            let sum = energy[(band * group)..<((band + 1) * group)].reduce(0, +)
            return SpectrumAnalyzer.level(amplitude: sum.squareRoot())
        }
    }
}

/// Wallpaper Engine's analysis as its documents and the measurements of the `wm` engine's
/// authors describe it (`vendor/_checkouts/WallpaperMachine/docs/features/audio-response.md`),
/// written anew:
///
/// - 30 spectra a second, each from its own block of `sampleRate / 30` frames (1600 at 48 kHz),
///   blocks back to back without overlap;
/// - a Hann window over the block, zero padding to a power of two (2048 at 48 kHz);
/// - 64 bands per channel: the first 16 one FFT bin wide (bins 1 to 16, about 23 Hz each at
///   48 kHz, up to about 400 Hz), the other 48 with edges that grow by a constant factor up to
///   bin 640 (15 kHz at 48 kHz); a band is always at least one bin;
/// - a band's amplitude is the square root of the power summed over its bins, scaled so that a
///   sine of amplitude A at a bin's centre gives A; its level is `1 + 20·log10(amplitude) / 48`,
///   not below 0;
/// - left and right from separate transforms; no smoothing.
///
/// At another sample rate the band edges keep their frequencies (the bin width follows the
/// real rate) and the block stays one thirtieth of a second.
public final class SpectrumAnalyzer {
    /// The reference the band edges are defined at.
    public static let referenceRate = 48_000.0
    public static let referenceFFTSize = 2048
    /// Spectra a second.
    public static let rate = 30.0
    /// The scale: 0 at this many dB below a full-scale sine.
    public static let floorDecibels: Float = 48
    static let linearBands = 16
    static let topBin = 640

    public let sampleRate: Double
    /// Frames one analysis reads.
    public let blockFrames: Int
    public let fftSize: Int
    /// Bin edges: band `b` sums bins `edges[b] ..< edges[b + 1]`.
    public let edges: [Int]
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private let amplitudeScale: Float
    private var padded: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var power: [Float]
    private var channel: [Float]

    public init(sampleRate: Double = SpectrumAnalyzer.referenceRate) {
        let rate = sampleRate.isFinite && sampleRate >= 8000 ? sampleRate : SpectrumAnalyzer.referenceRate
        self.sampleRate = rate
        blockFrames = max(64, Int((rate / Self.rate).rounded()))
        var size = Self.referenceFFTSize
        while size < blockFrames { size <<= 1 }
        fftSize = size
        log2n = vDSP_Length(Int(log2(Double(size)).rounded()))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: blockFrames)
        vDSP_hann_window(&window, vDSP_Length(blockFrames), Int32(vDSP_HANN_DENORM))
        let sum = window.reduce(0, +)
        amplitudeScale = sum > 0 ? 1 / sum : 0
        edges = Self.bandEdges(sampleRate: rate, fftSize: size)
        padded = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imaginary = [Float](repeating: 0, count: size / 2)
        power = [Float](repeating: 0, count: size / 2)
        channel = [Float](repeating: 0, count: blockFrames)
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    /// The band edges at the reference rate: one bin per band for the first 16 bands (bins 1 to
    /// 16), then a geometric series from bin 17 to bin 640 over the other 48, each edge rounded
    /// to a whole bin and at least one above the one before.
    public static func referenceEdges() -> [Int] {
        let bands = AudioSpectrum.bands
        let ratio = pow(Double(topBin) / Double(linearBands + 1), 1 / Double(bands - linearBands))
        var edges = [1]
        for band in 0..<bands {
            let upper: Int
            if band < linearBands {
                upper = band + 2
            } else {
                upper = Int((Double(topBin) * pow(ratio, Double(band - (bands - 1)))).rounded())
            }
            edges.append(max(upper, edges[band] + 1))
        }
        return edges
    }

    /// The reference edges moved to the bins of another rate and transform size, keeping their
    /// frequencies.
    public static func bandEdges(sampleRate: Double, fftSize: Int) -> [Int] {
        let reference = referenceEdges()
        let referenceWidth = referenceRate / Double(referenceFFTSize)
        let width = sampleRate / Double(fftSize)
        if referenceWidth == width { return reference }
        var edges: [Int] = []
        for (index, bin) in reference.enumerated() {
            var moved = Int((Double(bin) * referenceWidth / width).rounded())
            moved = max(moved, 1)
            if index > 0 { moved = max(moved, edges[index - 1] + 1) }
            edges.append(min(moved, fftSize / 2 - (reference.count - index)))
        }
        return edges
    }

    /// The level of an amplitude on the 48 dB scale.
    public static func level(amplitude: Float) -> Float {
        guard amplitude > 0, amplitude.isFinite else { return 0 }
        return max(0, 1 + 20 * log10(amplitude) / floorDecibels)
    }

    /// Analyses one block of `blockFrames` interleaved stereo frames. With `stereo` false the
    /// source had one channel (both sides carry it): it is analysed once.
    public func analyze(interleaved frames: UnsafePointer<Float>, stereo: Bool) -> AudioSpectrum {
        let leftEnergy = channelEnergy(frames, offset: 0)
        let rightEnergy = stereo ? channelEnergy(frames, offset: 1) : leftEnergy
        let left = leftEnergy.map { Self.level(amplitude: $0.squareRoot()) }
        let right = stereo ? rightEnergy.map { Self.level(amplitude: $0.squareRoot()) } : left
        return AudioSpectrum(left: left, right: right, leftEnergy: leftEnergy, rightEnergy: rightEnergy, stereo: stereo)
    }

    /// The analysis of an array of interleaved stereo frames (at least `blockFrames` of them;
    /// the first block is used).
    public func analyze(interleaved frames: [Float], stereo: Bool = true) -> AudioSpectrum {
        precondition(frames.count >= blockFrames * 2, "a block needs \(blockFrames) stereo frames")
        return frames.withUnsafeBufferPointer { analyze(interleaved: $0.baseAddress!, stereo: stereo) }
    }

    /// The energy of each of the 64 bands of one side (`offset` 0 left, 1 right).
    private func channelEnergy(_ frames: UnsafePointer<Float>, offset: Int) -> [Float] {
        let count = blockFrames
        channel.withUnsafeMutableBufferPointer { out in
            for index in 0..<count {
                let value = frames[index * 2 + offset]
                out[index] = value.isFinite ? value : 0
            }
        }
        for index in 0..<fftSize { padded[index] = 0 }
        vDSP_vmul(channel, 1, window, 1, &padded, 1, vDSP_Length(count))
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                padded.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complex in
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(fftSize / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                power.withUnsafeMutableBufferPointer { powerPointer in
                    vDSP_zvmags(&split, 1, powerPointer.baseAddress!, 1, vDSP_Length(fftSize / 2))
                }
            }
        }
        // The packed real transform gives twice the DFT; with the window's sum that makes a
        // sine of amplitude A at a bin centre come out as A.
        let scale = amplitudeScale * amplitudeScale
        var energy = [Float](repeating: 0, count: AudioSpectrum.bands)
        for band in 0..<AudioSpectrum.bands {
            var sum: Float = 0
            for bin in edges[band]..<edges[band + 1] { sum += power[bin] }
            energy[band] = sum * scale
        }
        return energy
    }

    /// The band that holds `frequency` (Hz), or nil outside the 64.
    public func band(of frequency: Double) -> Int? {
        let bin = Int((frequency / (sampleRate / Double(fftSize))).rounded())
        for band in 0..<AudioSpectrum.bands where bin >= edges[band] && bin < edges[band + 1] { return band }
        return nil
    }
}
