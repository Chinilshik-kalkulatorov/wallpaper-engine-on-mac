import Foundation
import SceneHostAudio
import Testing
@testable import AudioCore

/// The shared ring of SceneHostKit in use (increment 6, second stage): the sink both writers
/// write through, the agent's block reader, and the link of agent and helper through the ring
/// header and the JSON files. No device, no helper process: the two sides are objects here.
@Suite("Audio ring in use")
struct RingTests {
    final class Folder {
        let url: URL
        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("dg-ringtest-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        var ring: String { url.appendingPathComponent("pcm.ring").path }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @Test func theSinkWritesWholeBlocksThatTheReaderAnalyses() throws {
        let folder = try Folder()
        let file = try AudioRingFile.create(at: folder.ring)
        let sink = RingSink(file: file)
        let reader = try RingBlockReader(path: folder.ring)
        #expect(reader.nextBlock(blockFrames: { _ in 1600 }) == nil, "nothing written yet")
        sink.begin(PCMFormat(sampleRate: 48_000, sourceChannels: 2))
        let generator = ToneGenerator(frequencies: [760], amplitude: 0.5, sampleRate: 48_000)
        var frames = [Float](repeating: 0, count: 4000 * 2)
        // The reader's first read starts at the newest 1/30 s: write a little, read once, then more.
        frames.withUnsafeMutableBufferPointer { generator.render(into: $0.baseAddress!, frames: 100) }
        frames.withUnsafeBufferPointer { sink.write($0.baseAddress!, count: 100) }
        _ = reader.nextBlock(blockFrames: { _ in 1600 })
        for _ in 0..<2 {
            frames.withUnsafeMutableBufferPointer { generator.render(into: $0.baseAddress!, frames: 4000) }
            frames.withUnsafeBufferPointer { sink.write($0.baseAddress!, count: 4000) }
        }
        let block = try #require(reader.nextBlock(blockFrames: { _ in 1600 }))
        #expect(block.sampleRate == 48_000 && block.frames.count == 3200)
        #expect(reader.framesRead >= 8000, "\(reader.framesRead)")
        let analyzer = SpectrumAnalyzer()
        let spectrum = analyzer.analyze(interleaved: block.frames, stereo: true)
        #expect(SpectrumTestSupport.loudest(spectrum.left) == analyzer.band(of: 760), "the tone peaks in its band")
        #expect(spectrum.peak > 0.8 && spectrum.peak < 0.95, "−6 dBFS on the 48 dB scale: \(spectrum.peak)")
        // A new generation at another rate: the reader starts again with it.
        sink.end()
        #expect(!file.status.running)
        sink.begin(PCMFormat(sampleRate: 44_100, sourceChannels: 2))
        let other = ToneGenerator(frequencies: [760], amplitude: 0.5, sampleRate: 44_100)
        frames.withUnsafeMutableBufferPointer { other.render(into: $0.baseAddress!, frames: 4000) }
        frames.withUnsafeBufferPointer { sink.write($0.baseAddress!, count: 4000) }
        let next = try #require(reader.nextBlock(blockFrames: { rate in Int((Double(rate) / 30).rounded()) }))
        #expect(next.sampleRate == 44_100 && next.frames.count == 1470 * 2)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.ring)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    /// The agent's wanted flag goes into the header; the helper reads it from there and its
    /// state, permission and error code go into the header too; the agent reads them back.
    @Test func theLinkPassesThroughTheHeaderAndTheFiles() throws {
        let folder = try Folder()
        let file = try AudioRingFile.create(at: folder.ring)
        let files = AudioFiles(directory: folder.url)
        let agent = RingHelperLink(files: files, ring: file)
        let helperSide = RingHelperLink(files: files, ring: try AudioRingFile.openForWriting(at: folder.ring))
        try agent.writeControl(HelperControl(wanted: true, agentPid: 4242, excludePids: [77], serial: 1))
        #expect(file.control.wanted && file.control.wantedSequence == 1)
        var control = try #require(helperSide.readControl())
        #expect(control.wanted && control.agentPid == 4242 && control.excludePids == [77])
        // The header wins over the file for the flag.
        file.control.setWanted(false)
        control = try #require(helperSide.readControl())
        #expect(!control.wanted)
        try agent.writeControl(HelperControl(wanted: true, quit: true, agentPid: 4242, serial: 2))
        #expect(!file.control.wanted, "quit is never wanted")

        var report = HelperReport(pid: 555, mode: .capture, phase: .idle, permission: .notDetermined)
        helperSide.publish(report)
        #expect(file.control.helperState == .idle && file.control.permission == .notDetermined && file.control.helperPID == 555)
        report.phase = .failed
        report.errorCode = HelperError.startFailed.rawValue
        report.osStatus = 268_451_843
        helperSide.publish(report)
        #expect(file.control.helperState == .failed && file.control.errorCode == 268_451_843)
        report.osStatus = nil
        report.errorCode = HelperError.permissionDenied.rawValue
        report.permission = .denied
        helperSide.publish(report)
        #expect(file.control.errorCode == -1 && file.control.permission == .denied)
        // The header is newer than the file: the agent reads the state from it.
        file.control.setHelper(state: .capturing, permission: .granted, errorCode: 0, pid: 555)
        let read = try #require(agent.readReport())
        #expect(read.phase == .capturing && read.permission == .granted)
        // Another process in the header says nothing about this report.
        file.control.setHelper(state: .failed, permission: .denied, errorCode: 0, pid: 999)
        #expect(agent.readReport()?.phase == .failed && agent.readReport()?.permission == .denied, "the file's own words")
        report.phase = .ended
        helperSide.publish(report)
        #expect(file.control.helperState == .notRunning && file.control.helperPID == 0)
        // A permission request leaves the header alone.
        let request = RingHelperLink(files: files, ring: file, mode: .requestPermission)
        request.publish(HelperReport(pid: 1234, mode: .requestPermission, phase: .requesting, permission: .unknown))
        #expect(file.control.helperPID == 0 && files.permissionRequest.path.isEmpty == false)
        #expect(agent.readPermissionReport()?.pid == 1234)
    }

    /// The controller of the agent writes the flag into the header once the hub made the ring.
    @MainActor
    @Test func theHelperControllerUsesTheRingOnceItExists() throws {
        let folder = try Folder()
        let file = try AudioRingFile.create(at: folder.ring)
        let controller = HelperController(files: AudioFiles(directory: folder.url), mayStart: true,
                                          application: URL(fileURLWithPath: "/nowhere/Driftglass Audio.app"), agentPid: 4242,
                                          launcher: StartsNothing())
        controller.setWanted(true)
        #expect(!file.control.wanted, "no ring yet: the files only")
        controller.useRing(file)
        #expect(file.control.wanted, "the flag is written again into the header")
        controller.setWanted(false)
        #expect(!file.control.wanted)
        controller.shutdown()
        #expect(!file.control.wanted && JSONFile.read(HelperControl.self, from: AudioFiles(directory: folder.url).control)?.quit == true)
    }
}

@MainActor
final class StartsNothing: HelperLauncher {
    func launch(application: URL, arguments: [String], completion: @escaping @MainActor (Result<Int32, Error>) -> Void) {
        completion(.failure(SyntheticAudioError("nothing is started in a test")))
    }
    func isRunning(pid: Int32) -> Bool { false }
}

enum SpectrumTestSupport {
    static func loudest(_ levels: [Float]) -> Int { levels.indices.max { levels[$0] < levels[$1] }! }
}
