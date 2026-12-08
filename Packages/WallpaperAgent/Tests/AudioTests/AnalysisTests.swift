import Foundation
import Testing
@testable import AudioCore

/// The analysis (docs/02-architecture.md, "Agent: audio response", "Analysis") with tones made
/// here: no sound of the Mac is involved.
@Suite("Audio analysis")
struct AnalysisTests {
    /// One block of interleaved stereo frames of a sine (or silence on a side).
    static func block(_ frequencies: [Double], dBFS: Double = 0, left: Bool = true, right: Bool = true,
                      analyzer: SpectrumAnalyzer) -> [Float] {
        let generator = ToneGenerator(frequencies: frequencies, amplitude: pow(10, dBFS / 20), sampleRate: analyzer.sampleRate,
                                      left: left, right: right)
        var frames = [Float](repeating: 0, count: analyzer.blockFrames * 2)
        frames.withUnsafeMutableBufferPointer { generator.render(into: $0.baseAddress!, frames: analyzer.blockFrames) }
        return frames
    }

    static func loudest(_ levels: [Float]) -> Int {
        levels.indices.max { levels[$0] < levels[$1] }!
    }

    @Test func theBandEdgesAreOneBinWideBelow400HzAndGrowToBin640() {
        let edges = SpectrumAnalyzer.referenceEdges()
        #expect(edges.count == 65)
        #expect(Array(edges[0...16]) == Array(1...17), "bins 1 to 16 are one band each")
        #expect(edges.last == 640, "the top edge is bin 640, 15 kHz at 48 kHz")
        for index in 1..<edges.count { #expect(edges[index] > edges[index - 1]) }
        let analyzer = SpectrumAnalyzer()
        #expect(analyzer.blockFrames == 1600 && analyzer.fftSize == 2048 && analyzer.edges == edges)
        // The width of a bin at 48 kHz: 23.4 Hz; band 15 ends below 400 Hz.
        #expect(Double(edges[16]) * 48_000 / 2048 < 400)
    }

    /// The nine octave tones of the contract each peak in their own band, in order, and the
    /// band is the one their frequency falls in.
    @Test func eachOctaveToneOfTheContractPeaksInItsOwnBand() {
        let analyzer = SpectrumAnalyzer()
        var peaks: [Int] = []
        for frequency in [42.0, 95, 190, 380, 760, 1500, 3000, 6000, 12000] {
            let spectrum = analyzer.analyze(interleaved: Self.block([frequency], dBFS: -6, analyzer: analyzer))
            let peak = Self.loudest(spectrum.left)
            #expect(peak == analyzer.band(of: frequency), "\(frequency) Hz peaks in band \(peak), its frequency is in \(String(describing: analyzer.band(of: frequency)))")
            #expect(Self.loudest(spectrum.right) == peak)
            peaks.append(peak)
        }
        #expect(peaks == peaks.sorted() && Set(peaks).count == 9, "\(peaks)")
    }

    /// The 48 dB scale: a full-scale sine is about 1, −48 dBFS or below is 0, and every 6 dB
    /// moves the level by an eighth.
    @Test func theScaleIs48dBFromZeroToAboutOne() {
        let analyzer = SpectrumAnalyzer()
        // 750 Hz is bin 32 exactly: the whole sine lands in its band.
        // (A band of several bins also holds the sides of the window's main lobe: a little above 1.)
        let full = analyzer.analyze(interleaved: Self.block([750], dBFS: 0, analyzer: analyzer))
        #expect(full.peak > 0.97 && full.peak < 1.08, "\(full.peak)")
        let half = analyzer.analyze(interleaved: Self.block([750], dBFS: -24, analyzer: analyzer))
        #expect(abs(half.peak - (full.peak - 0.5)) < 0.002, "\(half.peak)")
        let floor = analyzer.analyze(interleaved: Self.block([750], dBFS: -48, analyzer: analyzer))
        #expect(floor.peak < 0.08 && abs(floor.peak - max(0, full.peak - 1)) < 0.002, "\(floor.peak)")
        // A tone in a band one bin wide (164 Hz is bin 7) is about 1 at full scale.
        let narrow = analyzer.analyze(interleaved: Self.block([164.0625], dBFS: 0, analyzer: analyzer))
        #expect(narrow.peak > 0.97 && narrow.peak <= 1.0001, "\(narrow.peak)")
        let below = analyzer.analyze(interleaved: Self.block([750], dBFS: -60, analyzer: analyzer))
        #expect(below.peak == 0)
        let silence = analyzer.analyze(interleaved: [Float](repeating: 0, count: analyzer.blockFrames * 2))
        #expect(silence.peak == 0 && silence.web128.allSatisfy { $0 == 0 })
        #expect(SpectrumAnalyzer.level(amplitude: 1) == 1 && SpectrumAnalyzer.level(amplitude: 0) == 0)
        #expect(abs(SpectrumAnalyzer.level(amplitude: pow(10, -24.0 / 20)) - 0.5) < 0.0001)
    }

    /// Left and right are separate transforms: a tone only on the left leaves the right at 0.
    @Test func aToneOnTheLeftOnlyLeavesTheRightSilent() {
        let analyzer = SpectrumAnalyzer()
        let spectrum = analyzer.analyze(interleaved: Self.block([760], dBFS: -6, right: false, analyzer: analyzer))
        #expect(spectrum.stereo)
        #expect((spectrum.left.max() ?? 0) > 0.8)
        #expect(spectrum.right.allSatisfy { $0 == 0 }, "\(spectrum.right.max() ?? -1)")
        let web = spectrum.web128
        #expect(web.count == 128 && Self.loudest(Array(web[0..<64])) == analyzer.band(of: 760) && web[64...].allSatisfy { $0 == 0 })
        // A mono source: both sides carry the one channel.
        let mono = analyzer.analyze(interleaved: Self.block([760], dBFS: -6, right: false, analyzer: analyzer), stereo: false)
        #expect(!mono.stereo && mono.left == mono.right)
    }

    /// The 32- and 16-band forms cover the same frequencies with the energy of the bands they
    /// merge: a tone peaks in the coarse band that holds its fine band, at about the same level.
    @Test func the16And32BandFormsMergeTheEnergyOfTheirBands() {
        let analyzer = SpectrumAnalyzer()
        for frequency in [95.0, 760, 3000, 12000] {
            let spectrum = analyzer.analyze(interleaved: Self.block([frequency], dBFS: -6, analyzer: analyzer))
            let fine = Self.loudest(spectrum.left)
            let thirtyTwo = spectrum.levels(32), sixteen = spectrum.levels(16)
            #expect(thirtyTwo.count == 32 && sixteen.count == 16)
            #expect(Self.loudest(thirtyTwo) == fine / 2, "\(frequency) Hz")
            #expect(Self.loudest(sixteen) == fine / 4, "\(frequency) Hz")
            // Merging never loses energy: the coarse level is at least the fine one.
            #expect(thirtyTwo[fine / 2] >= spectrum.left[fine] - 0.0001 && sixteen[fine / 4] >= thirtyTwo[fine / 2] - 0.0001)
            #expect(spectrum.levels(64) == spectrum.left.map { $0 } || spectrum.levels(64).enumerated().allSatisfy { abs($0.element - spectrum.left[$0.offset]) < 0.0001 })
        }
    }

    /// At 44.1 kHz the block is still a thirtieth of a second and the bands keep their
    /// frequencies.
    @Test func anotherSampleRateKeepsTheFrequenciesOfTheBands() {
        let analyzer = SpectrumAnalyzer(sampleRate: 44_100)
        #expect(analyzer.blockFrames == 1470 && analyzer.fftSize == 2048)
        let reference = SpectrumAnalyzer()
        for frequency in [95.0, 760, 3000, 12000] {
            let spectrum = analyzer.analyze(interleaved: Self.block([frequency], dBFS: -6, analyzer: analyzer))
            let peak = Self.loudest(spectrum.left)
            #expect(abs(peak - (reference.band(of: frequency) ?? -10)) <= 1, "\(frequency) Hz: band \(peak)")
        }
        let high = SpectrumAnalyzer(sampleRate: 96_000)
        #expect(high.blockFrames == 3200 && high.fftSize == 4096)
    }

    @Test func webValuesAreClampedAndNotANumberIsZero() {
        var spectrum = AudioSpectrum.silent
        spectrum.left[0] = 1.2
        spectrum.right[3] = .nan
        spectrum.right[4] = -0.5
        let web = spectrum.web128
        #expect(web[0] == 1 && web[64 + 3] == 0 && web[64 + 4] == 0)
    }
}
