import Foundation
import SceneHostAudio
import Testing
@testable import AudioCore

/// The agent's analysis against the `wm` engine's (docs/02-architecture.md, "Analysis": "A test
/// feeds the same tones to both and requires the same peak band for 42, 95, 190, 380, 760, 1500,
/// 3000, 6000 and 12000 Hz and levels within 0.05").
///
/// The engine is GPL and runs in its own process only: its numbers come from
/// `driftglass-scenehost-wm --audio-probe` (Packages/SceneHostWM), which feeds its analysis
/// successive blocks of 1600 frames from frame 0 and prints its 128 values (clamped to 0…1)
/// after each. The same samples come from SceneHostAudio's `AudioTestSource` here (the probe's
/// own generator), cut into the same blocks.
///
/// Two tests: one with the engine's numbers written down (taken with the probe on 2026-11-28,
/// engine `a27c032+driftglass.3`), which always runs; and one that runs the probe of the working
/// tree when it has been built and compares every value of every block.
@Suite("Audio analysis against the wm engine")
struct EngineCrossCheckTests {
    static let octaveTones: [Double] = [42, 95, 190, 380, 760, 1500, 3000, 6000, 12000]

    /// The probe's answer for `tone:<Hz>@-12`, second block: the band that peaks on the left and
    /// its level (taken on 2026-11-28 with `--blocks 3`; left and right were equal).
    static let engineTable: [(hertz: Double, band: Int, level: Float)] = [
        (42, 1, 0.7470), (95, 3, 0.7496), (190, 7, 0.7492), (380, 15, 0.7468), (760, 24, 0.8035),
        (1500, 33, 0.8081), (3000, 42, 0.8090), (6000, 51, 0.8081), (12000, 61, 0.8090),
    ]

    /// The agent's 128 values (left 0–63, right 64–127, clamped to 0…1 as the probe prints
    /// them) for the successive blocks of a source.
    static func ours(_ source: AudioTestSource, blocks: Int) -> [[Float]] {
        let analyzer = SpectrumAnalyzer()
        var frames = [Float](repeating: 0, count: analyzer.blockFrames * 2)
        var result: [[Float]] = []
        for _ in 0..<blocks {
            frames.withUnsafeMutableBufferPointer { source.render(into: $0.baseAddress!, frames: analyzer.blockFrames) }
            result.append(analyzer.analyze(interleaved: frames, stereo: true).web128)
        }
        return result
    }

    static func loudest(_ values: ArraySlice<Float>) -> Int {
        values.indices.max { values[$0] < values[$1] }! - values.startIndex
    }

    /// Always runs: the written-down engine numbers for the nine tones of the contract.
    @Test func theNineTonesPeakInTheEnginesBandsAtTheEnginesLevels() throws {
        for row in Self.engineTable {
            let source = try AudioTestSource(signal: .tones(frequencies: [row.hertz], dBFS: -12), sampleRate: 48_000)
            let values = Self.ours(source, blocks: 2)[1]
            let left = Self.loudest(values[0..<64]), right = Self.loudest(values[64..<128])
            #expect(left == row.band && right == row.band, "\(row.hertz) Hz: ours peaks in band \(left)/\(right), the engine's in \(row.band)")
            #expect(abs(values[row.band] - row.level) <= 0.05, "\(row.hertz) Hz: ours \(values[row.band]), the engine's \(row.level)")
            #expect(abs(values[64 + row.band] - row.level) <= 0.05)
        }
        // Nine different bands, rising.
        let bands = Self.engineTable.map(\.band)
        #expect(bands == bands.sorted() && Set(bands).count == 9)
    }

    // MARK: Against the probe of the working tree

    static var probe: URL? {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("SceneHostWM/.build/debug/driftglass-scenehost-wm")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    struct ProbeAnswer: Decodable {
        struct Block: Decodable { var generation: Int; var bins: [Float] }
        var engineVersion: String
        var stereo: Bool
        var blocks: [Block]
    }

    static func runProbe(_ source: String, blocks: Int) throws -> ProbeAnswer {
        let process = Process()
        process.executableURL = probe
        process.arguments = ["--audio-probe", source, "--blocks", String(blocks)]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SyntheticAudioError("the probe exited with \(process.terminationStatus)") }
        return try JSONDecoder().decode(ProbeAnswer.self, from: data)
    }

    /// A stereo float WAV: `left` and `right` hold the samples of each side.
    static func writeWAV(_ url: URL, left: [Float], right: [Float], rate: Int = 48_000) throws {
        var data = Data()
        func u32(_ value: Int) { var v = UInt32(value).littleEndian; data.append(Data(bytes: &v, count: 4)) }
        func u16(_ value: Int) { var v = UInt16(value).littleEndian; data.append(Data(bytes: &v, count: 2)) }
        let bytes = left.count * 8
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(3); u16(2); u32(rate); u32(rate * 8); u16(8); u16(32)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        for index in left.indices {
            var l = left[index].bitPattern.littleEndian, r = right[index].bitPattern.littleEndian
            data.append(Data(bytes: &l, count: 4)); data.append(Data(bytes: &r, count: 4))
        }
        try data.write(to: url)
    }

    /// One row of the comparison.
    struct Row: CustomStringConvertible {
        var name: String
        var blocks: Int
        var engineBand: Int
        var engineLevel: Float
        var ourBand: Int
        var ourLevel: Float
        var samePeakBlocks: Int
        var largestDifference: Float
        var description: String {
            "\(name) | \(engineBand) | \(String(format: "%.3f", engineLevel)) | \(ourBand) | \(String(format: "%.3f", ourLevel)) | "
                + "\(samePeakBlocks) of \(blocks) | \(String(format: "%.4f", largestDifference))"
        }
    }

    static func compare(_ name: String, engine: ProbeAnswer, ours: [[Float]], peakSide: Range<Int> = 0..<64) -> Row {
        var same = 0, largest: Float = 0
        var row = Row(name: name, blocks: engine.blocks.count, engineBand: 0, engineLevel: 0, ourBand: 0, ourLevel: 0, samePeakBlocks: 0,
                      largestDifference: 0)
        for (index, block) in engine.blocks.enumerated() {
            let mine = ours[index]
            for value in 0..<128 { largest = max(largest, abs(block.bins[value] - mine[value])) }
            let theirs = loudest(block.bins[peakSide]), our = loudest(mine[peakSide])
            // A block whose loudest band is silent on both (the quiet side of a one-sided tone)
            // has no peak to compare.
            if theirs == our || (block.bins[peakSide].max() ?? 0) == 0 { same += 1 }
            if index == min(1, engine.blocks.count - 1) {
                row.engineBand = theirs
                row.engineLevel = block.bins[peakSide.lowerBound + theirs]
                row.ourBand = our
                row.ourLevel = mine[peakSide.lowerBound + our]
            }
        }
        row.samePeakBlocks = same
        row.largestDifference = largest
        return row
    }

    /// Runs the engine's own analysis (the probe of the working tree) on the nine tones, a sweep
    /// from 20 Hz to 20 kHz (all 300 blocks of its 10 s) and a tone on the left only, and requires
    /// the same peak band in every block and every one of the 128 values within 0.05. Prints the
    /// table.
    @Test(.enabled(if: probe != nil, "Packages/SceneHostWM has not been built"))
    func theEnginesOwnAnalysisAgreesWithOursOnTonesASweepAndOneSide() throws {
        var rows: [Row] = []
        for hertz in Self.octaveTones {
            let text = "tone:\(Int(hertz))@-12"
            let engine = try Self.runProbe(text, blocks: 6)
            #expect(engine.stereo)
            let mine = Self.ours(try AudioTestSource(signal: try AudioTestSignal.parse(text), sampleRate: 48_000), blocks: 6)
            rows.append(Self.compare(text, engine: engine, ours: mine))
        }
        do {
            let engine = try Self.runProbe("sweep@-12", blocks: 300)
            let mine = Self.ours(try AudioTestSource(signal: .sweep(dBFS: -12), sampleRate: 48_000), blocks: 300)
            rows.append(Self.compare("sweep@-12 (20 Hz to 20 kHz, 300 blocks)", engine: engine, ours: mine))
        }
        do {
            // 760 Hz at −12 dBFS on the left, silence on the right, through a WAV file.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dg-crosscheck-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let count = 1600 * 6
            let amplitude = Float(pow(10, -12.0 / 20))
            let left = (0..<count).map { Float(sin(2 * Double.pi * 760 * Double($0) / 48_000)) * amplitude }
            let wav = folder.appendingPathComponent("left.wav")
            try Self.writeWAV(wav, left: left, right: Array(repeating: 0, count: count))
            let engine = try Self.runProbe("file:\(wav.path)", blocks: 6)
            let generator = ToneGenerator(frequencies: [760], amplitude: pow(10, -12.0 / 20), sampleRate: 48_000, left: true, right: false)
            let analyzer = SpectrumAnalyzer()
            var frames = [Float](repeating: 0, count: 3200)
            var mine: [[Float]] = []
            for _ in 0..<6 {
                frames.withUnsafeMutableBufferPointer { generator.render(into: $0.baseAddress!, frames: 1600) }
                mine.append(analyzer.analyze(interleaved: frames, stereo: true).web128)
            }
            let row = Self.compare("tone:760@-12 left only (WAV)", engine: engine, ours: mine)
            rows.append(row)
            // The right side stays silent in both.
            for block in engine.blocks { #expect(block.bins[64..<128].allSatisfy { $0 == 0 }, "the engine's right side is not silent") }
            for block in mine { #expect(block[64..<128].allSatisfy { $0 == 0 }, "our right side is not silent") }
        }
        print("engine analysis cross-check (wm \((try? Self.runProbe("tone:95@-12", blocks: 1).engineVersion) ?? "?")):")
        print("source | engine peak band | engine level | our peak band | our level | blocks with the same peak band | largest difference of 128 values, all blocks")
        for row in rows {
            print(row)
            #expect(row.samePeakBlocks == row.blocks, "\(row.name): the peak band differs in \(row.blocks - row.samePeakBlocks) block(s)")
            #expect(row.largestDifference <= 0.05, "\(row.name): a value differs by \(row.largestDifference)")
        }
        // The written-down table is what the engine says now.
        for (row, written) in zip(rows.prefix(9), Self.engineTable) {
            #expect(row.engineBand == written.band && abs(row.engineLevel - written.level) < 0.002, "\(row.name): the engine now says \(row)")
        }
    }
}
