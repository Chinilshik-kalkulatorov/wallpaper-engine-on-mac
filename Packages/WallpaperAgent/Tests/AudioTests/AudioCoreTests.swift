import Foundation
import Testing
@testable import AudioCore
import SceneHostAudio

@Suite("Audio core: ring, sources, demand, cadence")
struct AudioCoreTests {
    // MARK: Ring and meter

    @Test func theRingGivesBackWhatWasWrittenAcrossItsEnd() {
        let ring = PCMRing(capacity: 4096)
        #expect(ring.capacity == 4096 && ring.framesWritten == 0 && ring.format == nil)
        ring.begin(PCMFormat(sampleRate: 48_000, sourceChannels: 2))
        var written: [Float] = []
        for chunk in 0..<10 {
            var frames: [Float] = []
            for index in 0..<1000 {
                let value = Float(chunk * 1000 + index)
                frames.append(value)
                frames.append(-value)
            }
            frames.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 1000) }
            written += frames
        }
        #expect(ring.framesWritten == 10_000 && ring.format?.sampleRate == 48_000)
        var out = [Float](repeating: 0, count: 2000 * 2)
        // The newest 2000 frames, which lie across the end of the storage.
        do { let ok = out.withUnsafeMutableBufferPointer { ring.read(from: 8000, count: 2000, into: $0.baseAddress!) }; #expect(ok) }
        #expect(out == Array(written[16_000..<20_000]))
        // Overwritten long ago, and not written yet.
        do { let ok = out.withUnsafeMutableBufferPointer { ring.read(from: 1000, count: 100, into: $0.baseAddress!) }; #expect(!ok) }
        do { let ok = out.withUnsafeMutableBufferPointer { ring.read(from: 9_950, count: 100, into: $0.baseAddress!) }; #expect(!ok) }
        #expect(ring.lastWriteTime > 0)
        ring.end()
        #expect(ring.format == nil && ring.framesWritten == 10_000)
    }

    @Test func aWriteLargerThanTheRingKeepsTheNewestFrames() {
        let ring = PCMRing(capacity: 4096)
        var frames: [Float] = []
        for index in 0..<5000 { frames += [Float(index), Float(index)] }
        frames.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 5000) }
        var out = [Float](repeating: 0, count: 8)
        do { let ok = out.withUnsafeMutableBufferPointer { ring.read(from: 4996, count: 4, into: $0.baseAddress!) }; #expect(ok) }
        #expect(out == [4996, 4996, 4997, 4997, 4998, 4998, 4999, 4999])
    }

    @Test func theMeterCountsFramesAndKeepsThePeakUntilAsked() {
        let next = PCMRing(capacity: 4096)
        let meter = PCMMeter(next: next)
        meter.begin(PCMFormat(sampleRate: 44_100, sourceChannels: 1))
        let frames: [Float] = [0.1, 0.1, -0.7, -0.7, 0.3, .nan]
        frames.withUnsafeBufferPointer { meter.write($0.baseAddress!, count: 3) }
        #expect(meter.framesCounted == 3 && next.framesWritten == 3 && next.format?.sampleRate == 44_100)
        #expect(abs(meter.takePeak() - 0.7) < 0.0001)
        #expect(meter.takePeak() == 0)
    }

    // MARK: Synthetic sources

    @Test func theTestVariableIsReadAsTheContractWritesIt() {
        #expect(SyntheticAudioSpec.parse("off") == .success(.off))
        // One parser with SceneHostKit (review of 2026-11-28): the same text, the same sound,
        // −12 dBFS by default, and `sweep@<dBFS>` is taken.
        #expect(SyntheticAudioSpec.parse("sweep") == .success(.sweep(dBFS: -12)))
        #expect(SyntheticAudioSpec.parse("sweep@-3") == .success(.sweep(dBFS: -3)))
        #expect(SyntheticAudioSpec.parse("tone:760") == .success(.tone(frequencies: [760], dBFS: -12)))
        for text in ["off", "tone:760", "tone:95+760+3000@-12", "sweep", "sweep@-20", "file:/tmp/a.wav"] {
            let theirs = try? AudioTestSignal.parse(text)
            guard case .success(let ours) = SyntheticAudioSpec.parse(text) else {
                Issue.record("\(text) was refused")
                continue
            }
            switch (ours, theirs) {
            case (.off, .off?): break
            case (.tone(let f, let l), .tones(let g, let m)?): #expect(f == g && l == m, "\(text)")
            case (.sweep(let l), .sweep(let m)?): #expect(l == m, "\(text)")
            case (.file(let p), .file(let q)?): #expect(p == q, "\(text)")
            default: Issue.record("\(text): \(ours) against \(String(describing: theirs))")
            }
        }
        #expect(throws: SyntheticAudioError.self) { try SyntheticAudioSpec.tone(frequencies: [30_000], dBFS: -12).makeGenerator(sampleRate: 48_000) }
        #expect(SyntheticAudioSpec.parse("tone:95+760+3000@-12") == .success(.tone(frequencies: [95, 760, 3000], dBFS: -12)))
        #expect(SyntheticAudioSpec.parse("file:/tmp/a.wav") == .success(.file(path: "/tmp/a.wav")))
        for wrong in ["tone:", "tone:abc", "tone:760@+3", "tone:0", "file:a.wav", "noise", "tone:760@"] {
            guard case .failure = SyntheticAudioSpec.parse(wrong) else {
                Issue.record("\(wrong) was accepted")
                continue
            }
        }
        #expect(SyntheticAudioSpec.tone(frequencies: [1], dBFS: 0).sourceName == "test-tone")
        #expect(SyntheticAudioSpec.sweep(dBFS: -12).sourceName == "test-sweep" && SyntheticAudioSpec.file(path: "/x").sourceName == "test-file")
        #expect(SyntheticAudioSpec.off.sourceName == "none")
    }

    /// A WAV file of 16-bit mono at 24 kHz and one of float stereo, written here.
    static func wav(format: Int, channels: Int, rate: Int, bits: Int, samples: [Double]) -> Data {
        var bytes: [UInt8] = []
        func little(_ value: Int, _ count: Int) { for index in 0..<count { bytes.append(UInt8((value >> (8 * index)) & 0xff)) } }
        let width = bits / 8
        let dataSize = samples.count * width
        bytes += Array("RIFF".utf8); little(36 + dataSize, 4); bytes += Array("WAVE".utf8)
        bytes += Array("fmt ".utf8); little(16, 4); little(format, 2); little(channels, 2); little(rate, 4)
        little(rate * channels * width, 4); little(channels * width, 2); little(bits, 2)
        bytes += Array("data".utf8); little(dataSize, 4)
        for sample in samples {
            if format == 3 {
                little(Int(Float(sample).bitPattern), 4)
            } else {
                little(Int(Int16(max(-32768, min(32767, (sample * 32768).rounded())))) & 0xffff, 2)
            }
        }
        return Data(bytes)
    }

    @Test func wavFilesAreReadAndBroughtToTheStreamsRate() throws {
        let mono = try WAVFile(data: Self.wav(format: 1, channels: 1, rate: 24_000, bits: 16, samples: [0, 0.5, -0.5, 0.25]))
        #expect(mono.channels == 1 && mono.sampleRate == 24_000)
        #expect(mono.stereoFrames == [0, 0, 0.5, 0.5, -0.5, -0.5, 0.25, 0.25])
        let doubled = mono.resampled(to: 48_000)
        #expect(doubled.count == 16 && doubled[2] == 0.25 && doubled[4] == 0.5)
        let stereo = try WAVFile(data: Self.wav(format: 3, channels: 2, rate: 48_000, bits: 32, samples: [0.1, -0.2, 0.3, -0.4]))
        #expect(stereo.stereoFrames == [0.1, -0.2, 0.3, -0.4] && stereo.resampled(to: 48_000) == stereo.stereoFrames)
        #expect(throws: SyntheticAudioError.self) { try WAVFile(data: Data("RIFF0000WAVE".utf8)) }
        #expect(throws: SyntheticAudioError.self) { try WAVFile(data: Self.wav(format: 2, channels: 1, rate: 8000, bits: 4, samples: [])) }
        // Through the file source, looped.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("dg-wav-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try Self.wav(format: 1, channels: 1, rate: 48_000, bits: 16, samples: [0.5, -0.5]).write(to: scratch)
        let generator = try SyntheticAudioSpec.file(path: scratch.path).makeGenerator()
        var out = [Float](repeating: 0, count: 10)
        out.withUnsafeMutableBufferPointer { generator.render(into: $0.baseAddress!, frames: 5) }
        #expect(out == [0.5, 0.5, -0.5, -0.5, 0.5, 0.5, -0.5, -0.5, 0.5, 0.5] && generator.isMono)
    }

    @Test func theSyntheticWriterWritesAtRealTime() async throws {
        let ring = PCMRing()
        let writer = RealTimeWriter(generator: ToneGenerator(frequencies: [760], amplitude: 0.5, sampleRate: 48_000), sink: ring)
        writer.start()
        #expect(ring.format == PCMFormat(sampleRate: 48_000, sourceChannels: 2))
        let started = Date()
        try await Task.sleep(nanoseconds: 600_000_000)
        let elapsed = Date().timeIntervalSince(started)
        let frames = Double(ring.framesWritten)
        writer.stop()
        #expect(ring.format == nil, "the stream ended")
        // About 48000 frames a second, within the 10 ms tick and the scheduling of a busy machine.
        #expect(frames > (elapsed - 0.1) * 48_000 && frames < (elapsed + 0.05) * 48_000, "\(frames) frames in \(elapsed) s")
        let after = ring.framesWritten
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(ring.framesWritten == after, "nothing after the stop")
    }

    // MARK: Demand

    @Test func demandFollowsTheDisplaysWithAGraceOfThreeSeconds() {
        var demand = AudioDemand()
        do { let wanted = demand.update(rule: true, asking: [], now: 0); #expect(!wanted) }
        do { let wanted = demand.update(rule: true, asking: [2, 1, 2], now: 1); #expect(wanted && demand.displays == [1, 2]) }
        // The last display stops asking (a pause, a hold, a playlist fade): still wanted for 3 s.
        do { let wanted = demand.update(rule: true, asking: [], now: 10); #expect(wanted) }
        #expect(demand.graceEnds == 13 && demand.wanted(at: 12.9) && !demand.wanted(at: 13))
        // Asked again within the grace: no stop at all.
        do { let wanted = demand.update(rule: true, asking: [1], now: 12); #expect(wanted && demand.graceEnds == nil) }
        // The rule off ends it at once, grace or not.
        do { let wanted = demand.update(rule: false, asking: [1], now: 12.5); #expect(!wanted && demand.graceEnds == nil) }
        do { let wanted = demand.update(rule: true, asking: [1], now: 13); #expect(wanted) }
        _ = demand.update(rule: true, asking: [], now: 20)
        do { let wanted = demand.update(rule: false, asking: [], now: 20.5); #expect(!wanted) }
    }

    // MARK: Listener cadence

    @Test func freshSpectraGoOutAtMostThirtyASecond() {
        var cadence = ListenerCadence()
        var delivered: [Double] = []
        // A tick every 5 ms with a new spectrum each time: far more than 30 a second.
        var time = 0.0
        while time < 3 {
            if cadence.decide(now: time, fresh: true, capturing: true) == .spectrum { delivered.append(time) }
            time += 0.005
        }
        #expect(delivered.count >= 88 && delivered.count <= 91, "\(delivered.count) in 3 s")
        for window in stride(from: 0.0, to: 2.0, by: 0.1) {
            #expect(delivered.filter { $0 >= window && $0 < window + 1 }.count <= 31)
        }
    }

    @Test func betweenTwoBlocksOfARunningCaptureNothingGoes() {
        var cadence = ListenerCadence()
        do { let delivery = cadence.decide(now: 0, fresh: true, capturing: true); #expect(delivery == .spectrum) }
        do { let delivery = cadence.decide(now: 0.04, fresh: false, capturing: true); #expect(delivery == nil) }
        do { let delivery = cadence.decide(now: 0.08, fresh: true, capturing: true); #expect(delivery == .spectrum) }
    }

    @Test func afterCaptureStopsZerosGoAtEveryTickFor15sThenOnceASecond() {
        var cadence = ListenerCadence()
        do { let delivery = cadence.decide(now: 0, fresh: true, capturing: true); #expect(delivery == .spectrum) }
        var zeros: [Double] = []
        var time = 1.0 / 30
        while time < 6 {
            if let delivery = cadence.decide(now: time, fresh: false, capturing: false) {
                #expect(delivery == .zeros)
                zeros.append(time)
            }
            time += 1.0 / 60
        }
        let tail = zeros.filter { $0 < 1.5 }
        #expect(tail.count >= 42 && tail.count <= 46, "every tick of the 1.5 s: \(tail.count)")
        let beats = zeros.filter { $0 >= 1.6 }
        #expect(beats.count >= 4 && beats.count <= 5, "then once a second: \(beats)")
        for (a, b) in zip(beats, beats.dropFirst()) { #expect(b - a > 0.95 && b - a < 1.05) }
    }

    @Test func aListenerWithNothingCapturedGetsZerosOnceASecond() {
        var cadence = ListenerCadence()
        var zeros: [Double] = []
        var time = 0.0
        while time < 4.01 {
            if cadence.decide(now: time, fresh: false, capturing: false) == .zeros { zeros.append(time) }
            time += 1.0 / 60
        }
        #expect(zeros.first == 0, "the first at once")
        #expect(zeros.count == 5, "\(zeros)")
    }

    // MARK: The interlock

    @Test func onlyTheOwnersAgentOrAnExplicitSwitchMayStartTheHelper() {
        #expect(AudioInterlock.mayStartHelper(defaultRuntime: true, environment: [:]))
        #expect(!AudioInterlock.mayStartHelper(defaultRuntime: false, environment: [:]))
        #expect(!AudioInterlock.mayStartHelper(defaultRuntime: false, environment: ["DRIFTGLASS_AUDIO_ALLOW_REAL": "yes"]))
        #expect(AudioInterlock.mayStartHelper(defaultRuntime: false, environment: ["DRIFTGLASS_AUDIO_ALLOW_REAL": "1"]))
        #expect(AudioInterlock.source(defaultRuntime: false, environment: [:]).kind == .none)
        #expect(AudioInterlock.source(defaultRuntime: true, environment: [:]).kind == .system)
        let tone = AudioInterlock.source(defaultRuntime: false, environment: ["DRIFTGLASS_TEST_AUDIO": "tone:760"])
        #expect(tone.kind == .testTone && tone.synthetic == .tone(frequencies: [760], dBFS: -12))
        // A synthetic source wins over system sound, also for the owner's directory.
        #expect(AudioInterlock.source(defaultRuntime: true, environment: ["DRIFTGLASS_TEST_AUDIO": "sweep"]).kind == .testSweep)
        #expect(AudioInterlock.source(defaultRuntime: true, environment: ["DRIFTGLASS_TEST_AUDIO": "off"]).kind == .none)
        let wrong = AudioInterlock.source(defaultRuntime: false, environment: ["DRIFTGLASS_TEST_AUDIO": "loud"])
        #expect(wrong.kind == .none && wrong.error?.contains("DRIFTGLASS_TEST_AUDIO") == true)
    }

    @Test func jsonFilesAreWrittenInOnePieceAndOwnerOnly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dg-audio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = AudioFiles(directory: directory)
        let link = FileHelperLink(files: files)
        try link.writeControl(HelperControl(wanted: true, agentPid: 12, excludePids: [3], serial: 4))
        #expect(link.readControl() == HelperControl(wanted: true, agentPid: 12, excludePids: [3], serial: 4))
        let mode = try FileManager.default.attributesOfItem(atPath: files.control.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let dirMode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        #expect(dirMode == 0o700)
        var report = HelperReport(pid: 5, mode: .capture, phase: .capturing, permission: .granted)
        report.frames = 99
        link.publish(report)
        #expect(link.readReport()?.frames == 99 && link.readPermissionReport() == nil)
        FileHelperLink(files: files, mode: .requestPermission).publish(HelperReport(pid: 6, mode: .requestPermission, phase: .ended, permission: .denied))
        #expect(link.readPermissionReport()?.permission == .denied)
        link.removePermissionReport()
        #expect(link.readPermissionReport() == nil)
        #expect(AudioFiles.inRuntime(URL(fileURLWithPath: "/r")).ring.path == "/r/audio/pcm.ring")
    }
}
