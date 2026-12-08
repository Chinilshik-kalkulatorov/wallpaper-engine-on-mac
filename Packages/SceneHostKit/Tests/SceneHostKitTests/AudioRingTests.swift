import CSceneHostAudio
import Foundation
import SceneHostAudio
import SceneHostKit
import Testing

/// The audio ring of increment 6: layout, a writer and readers at real speed, overrun, a writer
/// that begins again, hostile files, and the control fields between two processes.
@Suite(.serialized) struct AudioRingTests {
    // MARK: Helpers

    static func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dg-ring-\(getpid())-\(UInt32.random(in: 0...UInt32.max))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Frame n as two exact floats in 0..<1: the low and the high eleven bits.
    static func encode(_ n: Int) -> (Float, Float) {
        (Float(n & 2047) / 2048, Float((n >> 11) & 2047) / 2048)
    }

    static func decode(_ left: Float, _ right: Float) -> Int {
        Int((left * 2048).rounded()) | Int((right * 2048).rounded()) << 11
    }

    /// Writes frames `from..<to` (encoded) in pieces of `piece`.
    static func write(_ writer: AudioRingWriter, from: Int, to: Int, piece: Int = 997) {
        var buffer = [Float](repeating: 0, count: piece * 2)
        var n = from
        while n < to {
            let count = min(piece, to - n)
            for index in 0..<count {
                let (left, right) = encode(n + index)
                buffer[index * 2] = left
                buffer[index * 2 + 1] = right
            }
            buffer.withUnsafeBufferPointer { writer.write(stereo: $0.baseAddress!, frames: count) }
            n += count
        }
    }

    /// The frame numbers of a read.
    static func numbers(_ buffer: UnsafeMutablePointer<Float>, _ count: Int) -> [Int] {
        (0..<count).map { decode(buffer[$0 * 2], buffer[$0 * 2 + 1]) }
    }

    /// A header of 4096 bytes with these static fields (the rest zero).
    static func header(magic: UInt32 = AudioRingLayout.magic, version: UInt32 = 1, headerBytes: UInt32 = 4096,
                       channels: UInt32 = 2, capacity: UInt32 = 4096, maximumWrite: UInt32? = nil) -> Data {
        var data = Data(count: 4096)
        func put(_ offset: Int, _ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { data.replaceSubrange(offset..<offset + 4, with: $0) }
        }
        put(0, magic); put(4, version); put(8, headerBytes); put(12, channels); put(16, capacity)
        put(20, maximumWrite ?? capacity / 4)
        return data
    }

    static func readerError(_ path: String) -> AudioRingError? {
        do {
            _ = try AudioRingReader(path: path)
            return nil
        } catch {
            return error
        }
    }

    // MARK: Layout

    @Test func theFileHasTheLayoutOfTheReadme() throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path, sampleRate: 44100)
        #expect(file.capacityFrames == 65536)
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect((attributes[.size] as? Int) == 4096 + 65536 * 8)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        let writer = file.writer
        writer.begin(sampleRate: 48000)
        var frames: [Float] = [0.25, -0.5, 0.125, 1]
        frames.withUnsafeMutableBufferPointer { writer.write(stereo: $0.baseAddress!, frames: 2) }
        file.control.setWanted(true)
        file.control.setHelper(state: .capturing, permission: .denied, errorCode: -66, pid: 4242)
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        func u32(_ at: Int) -> UInt32 { data[at..<at + 4].withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) } }
        func i32(_ at: Int) -> Int32 { Int32(bitPattern: u32(at)) }
        func u64(_ at: Int) -> UInt64 { UInt64(u32(at)) | UInt64(u32(at + 4)) << 32 }
        func f32(_ at: Int) -> Float { Float(bitPattern: u32(at)) }
        #expect(data[0..<4].elementsEqual("DGAR".utf8))
        #expect(u32(0) == 0x5241_4744 && u32(4) == 1 && u32(8) == 4096 && u32(12) == 2 && u32(16) == 65536 && u32(20) == 16384)
        #expect(u64(64) == 2, "frames_written")
        #expect(u64(72) == 1, "generation")
        #expect(u64(80) > 0, "last_write_ns")
        #expect(u32(88) == 48000 && u32(92) == 1 && i32(96) == getpid())
        #expect(u32(128) == 1 && u32(160) == 1, "wanted and its sequence")
        #expect(u32(132) == 2 && u32(136) == 2 && i32(140) == -66 && i32(144) == 4242 && u32(148) == 1 && u64(152) > 0)
        #expect([f32(4096), f32(4100), f32(4104), f32(4108)] == [0.25, -0.5, 0.125, 1])
        // The C header says the same offsets.
        #expect(DG_AR_FRAMES_WRITTEN == 64 && DG_AR_GENERATION == 72 && DG_AR_LAST_WRITE_NS == 80 && DG_AR_SAMPLE_RATE == 88)
        #expect(DG_AR_RUNNING == 92 && DG_AR_WRITER_PID == 96 && DG_AR_WANTED == 128 && DG_AR_HELPER_STATE == 132)
        #expect(DG_AR_PERMISSION == 136 && DG_AR_ERROR_CODE == 140 && DG_AR_HELPER_PID == 144 && DG_AR_HELPER_SEQUENCE == 148)
        #expect(DG_AR_HELPER_UPDATED_NS == 152 && DG_AR_WANTED_SEQUENCE == 160)
        writer.end()
        #expect(file.status.running == false && file.status.framesWritten == 2)
    }

    @Test func theWriterTakesMonoSeparateAndWideFrames() throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path, capacityFrames: 4096)
        let reader = try AudioRingReader(path: path)
        let writer = file.writer
        writer.begin(sampleRate: 48000)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
        defer { buffer.deallocate() }
        _ = reader.read(into: buffer, maximumFrames: 4096)
        let mono: [Float] = [0.1, 0.2, 0.3]
        mono.withUnsafeBufferPointer { writer.write(interleaved: $0.baseAddress!, channels: 1, frames: 3) }
        let left: [Float] = [0.4, 0.5], right: [Float] = [-0.4, -0.5]
        left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in writer.write(left: l.baseAddress!, right: r.baseAddress!, frames: 2) } }
        left.withUnsafeBufferPointer { writer.write(left: $0.baseAddress!, right: nil, frames: 2) }
        let wide: [Float] = [0.6, -0.6, 9, 9, 0.7, -0.7, 9, 9]
        wide.withUnsafeBufferPointer { writer.write(interleaved: $0.baseAddress!, channels: 4, frames: 2) }
        let read = reader.read(into: buffer, maximumFrames: 4096)
        #expect(read.frames == 9 && read.sampleRate == 48000 && read.writerRunning)
        #expect(Array(UnsafeBufferPointer(start: buffer, count: 18)) == [0.1, 0.1, 0.2, 0.2, 0.3, 0.3, 0.4, -0.4, 0.5, -0.5,
                                                                         0.4, 0.4, 0.5, 0.5, 0.6, -0.6, 0.7, -0.7])
    }

    // MARK: Real speed

    /// One writer at 48 kHz in blocks of 10 ms, three readers on threads of their own every 4 ms:
    /// every reader gets every frame once, in order, with nothing skipped.
    @Test func aWriterAndThreeReadersAtRealSpeedLoseNothing() async throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path)
        let total = 48000 * 2
        final class Seen: @unchecked Sendable {
            let lock = NSLock()
            var numbers: [[Int]] = [[], [], []]
            var skipped = [0, 0, 0]
            var restarts = [0, 0, 0]
            var finishedReaders = 0
        }
        let seen = Seen()
        let done = ManagedAtomicFlag()
        var threads: [Thread] = []
        for index in 0..<3 {
            let reader = try AudioRingReader(path: path)
            let thread = Thread {
                let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 4096 * 2)
                defer { buffer.deallocate() }
                var finishing = 0
                while finishing < 3 {
                    if done.value { finishing += 1 }
                    while true {
                        let read = reader.read(into: buffer, maximumFrames: 4096)
                        let numbers = Self.numbers(buffer, read.frames)
                        seen.lock.withLock {
                            seen.numbers[index].append(contentsOf: numbers)
                            seen.skipped[index] += read.skippedFrames
                            if read.restarted { seen.restarts[index] += 1 }
                        }
                        if read.frames == 0 { break }
                    }
                    usleep(4000)
                }
                seen.lock.withLock { seen.finishedReaders += 1 }
            }
            threads.append(thread)
        }
        let writer = file.writer
        writer.begin(sampleRate: 48000)
        for thread in threads { thread.start() }
        let writerThread = Thread {
            let start = Date()
            var written = 0
            while written < total {
                let due = min(total, Int(Date().timeIntervalSince(start) * 48000))
                if due > written {
                    Self.write(writer, from: written, to: due, piece: 480)
                    written = due
                }
                usleep(10_000)
            }
            done.set()
        }
        writerThread.start()
        let finished = await TestSupport.waitUntil(timeout: 15) {
            seen.lock.withLock { seen.finishedReaders } == 3 && done.value
        }
        #expect(finished)
        for index in 0..<3 {
            let (numbers, skipped, restarts) = seen.lock.withLock { (seen.numbers[index], seen.skipped[index], seen.restarts[index]) }
            #expect(skipped == 0, "reader \(index) skipped \(skipped)")
            #expect(restarts == 1, "reader \(index) saw \(restarts) generations")
            #expect(numbers.last == total - 1, "reader \(index) ended at \(String(describing: numbers.last))")
            // In order, every one once, from where the reader started.
            let first = numbers.first ?? 0
            #expect(numbers == Array(first..<(first + numbers.count)), "reader \(index): a gap or a repeat")
            #expect(first <= 1600, "reader \(index) started at \(first)")
        }
    }

    // MARK: Overrun and a new generation

    @Test func aReaderThatFellBehindSkipsToTheNewestFrames() throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path, capacityFrames: 4096)
        let reader = try AudioRingReader(path: path)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 8192 * 2)
        defer { buffer.deallocate() }
        let writer = file.writer
        writer.begin(sampleRate: 48000)
        #expect(reader.read(into: buffer, maximumFrames: 8192).frames == 0)
        Self.write(writer, from: 0, to: 13000)
        let read = reader.read(into: buffer, maximumFrames: 8192)
        // What the ring still holds safely: its capacity less the largest write (4096 - 1024).
        #expect(read.frames == 3072 && read.skippedFrames == 13000 - 3072, "\(read)")
        let numbers = Self.numbers(buffer, read.frames)
        #expect(numbers == Array((13000 - 3072)..<13000))
        // From there on nothing is lost.
        Self.write(writer, from: 13000, to: 14000)
        let next = reader.read(into: buffer, maximumFrames: 8192)
        #expect(next.frames == 1000 && next.skippedFrames == 0 && Self.numbers(buffer, 1000) == Array(13000..<14000))
    }

    @Test func aWriterThatBeginsAgainIsFollowed() throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path, capacityFrames: 4096)
        let reader = try AudioRingReader(path: path)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
        defer { buffer.deallocate() }
        // Nothing before a writer began.
        #expect(reader.read(into: buffer, maximumFrames: 4096) == .nothing)
        let writer = file.writer
        writer.begin(sampleRate: 48000)
        let first = reader.read(into: buffer, maximumFrames: 4096)
        #expect(first.restarted && first.frames == 0 && first.generation == 1)
        Self.write(writer, from: 0, to: 500)
        #expect(reader.read(into: buffer, maximumFrames: 4096).frames == 500)
        writer.end()
        #expect(reader.status.running == false)
        // The helper starts again on another device: a new generation at another rate.
        writer.begin(sampleRate: 44100)
        Self.write(writer, from: 0, to: 300)
        let again = reader.read(into: buffer, maximumFrames: 4096)
        #expect(again.restarted && again.sampleRate == 44100 && again.generation == 2 && again.frames == 300, "\(again)")
        #expect(Self.numbers(buffer, 300) == Array(0..<300))
        #expect(reader.readNewest(100, into: buffer).frames == 100 && Self.numbers(buffer, 100) == Array(200..<300))
    }

    // MARK: Hostile files

    @Test func aMissingOrHostileFileIsRefusedWithItsReason() throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        func file(_ name: String, _ data: Data) -> String {
            let path = root.appendingPathComponent(name).path
            FileManager.default.createFile(atPath: path, contents: data)
            return path
        }
        #expect(Self.readerError("relative/pcm.ring") == .notAbsolute("relative/pcm.ring"))
        let missing = root.appendingPathComponent("missing.ring").path
        #expect(Self.readerError(missing) == .missing(missing))
        #expect(Self.readerError(root.path) == .notAFile(root.path))
        let fifo = root.appendingPathComponent("fifo.ring").path
        #expect(mkfifo(fifo, 0o600) == 0)
        #expect(Self.readerError(fifo) == .notAFile(fifo))
        #expect(Self.readerError(file("empty", Data())) == .tooSmall(bytes: 0))
        #expect(Self.readerError(file("short", Data(count: 100))) == .tooSmall(bytes: 100))
        let body = Data(count: 4096 * 8)
        #expect(Self.readerError(file("magic", Self.header(magic: 0x1234_5678) + body)) == .wrongMagic(0x1234_5678))
        #expect(Self.readerError(file("version", Self.header(version: 2) + body)) == .wrongVersion(2))
        #expect(Self.readerError(file("headersize", Self.header(headerBytes: 8192) + body)) == .wrongHeaderSize(8192))
        #expect(Self.readerError(file("channels", Self.header(channels: 6) + body)) == .wrongChannelCount(6))
        #expect(Self.readerError(file("odd", Self.header(capacity: 5000) + body)) == .badCapacity(5000))
        #expect(Self.readerError(file("zero", Self.header(capacity: 0) + body)) == .badCapacity(0))
        #expect(Self.readerError(file("absurd", Self.header(capacity: 1 << 31) + body)) == .badCapacity(1 << 31))
        #expect(Self.readerError(file("maxwrite", Self.header(maximumWrite: 4096) + body)) == .badMaximumWrite(4096))
        #expect(Self.readerError(file("truncated", Self.header(capacity: 65536) + body)) == .shorterThanItsCapacity(bytes: 4096 + 4096 * 8, needed: 4096 + 65536 * 8))
        // Every reason is words.
        #expect(AudioRingError.badCapacity(5000).description.contains("power of two"))
        // The writer's side checks the same.
        #expect(throws: AudioRingError.wrongMagic(0x1234_5678)) { try AudioRingFile.openForWriting(at: root.appendingPathComponent("magic").path) }
    }

    @Test func hostileContentsAreReadWithoutHarm() throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path, capacityFrames: 4096)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 8192 * 2)
        defer { buffer.deallocate() }
        // Samples that are not numbers or beyond full scale arrive as 0 and clamped.
        let reader = try AudioRingReader(path: path)
        file.writer.begin(sampleRate: 48000)
        _ = reader.read(into: buffer, maximumFrames: 8192)
        let bad: [Float] = [.nan, .infinity, 2, -3, -.infinity, 0.5]
        bad.withUnsafeBufferPointer { file.writer.write(stereo: $0.baseAddress!, frames: 3) }
        let read = reader.read(into: buffer, maximumFrames: 8192)
        #expect(read.frames == 3 && Array(UnsafeBufferPointer(start: buffer, count: 6)) == [0, 0, 1, -1, 0, 0.5])
        // A count that jumps to the end of the numbers, and a sample rate of 0, through raw writes.
        let raw = try FileHandle(forUpdating: URL(fileURLWithPath: path))
        func poke(_ offset: UInt64, _ bytes: [UInt8]) throws {
            try raw.seek(toOffset: offset)
            raw.write(Data(bytes))
        }
        try poke(64, [UInt8](repeating: 0xFF, count: 8))
        let jumped = reader.read(into: buffer, maximumFrames: 8192)
        #expect(jumped.frames <= 3072 && jumped.frames > 0, "\(jumped)")
        try poke(88, [0, 0, 0, 0])
        #expect(reader.read(into: buffer, maximumFrames: 8192).frames == 0)
        #expect(reader.readNewest(100, into: buffer).frames == 0)
        // The header's capacity changed under a mapping: the reader keeps its own and stays inside.
        try poke(88, [0x80, 0xBB, 0, 0])            // 48000 again
        try poke(16, [0, 0, 0, 0x40])               // 1 << 30
        _ = reader.read(into: buffer, maximumFrames: 8192)
        _ = reader.readNewest(4096, into: buffer)
        // The file shrinks under the mapping: the reader stops and says why, and never touches it.
        try raw.truncate(atOffset: 4096)
        try raw.close()
        #expect(reader.read(into: buffer, maximumFrames: 8192) == .nothing)
        #expect(reader.readNewest(10, into: buffer) == .nothing)
        #expect(reader.stopped == .shrank(bytes: 4096, needed: 4096 + 4096 * 8))
    }

    // MARK: Two processes

    /// The agent's side here, the helper's side in another process (`scenehost-test
    /// --audio-ring-helper`): the wanted flag goes one way, the helper's state, permission and
    /// process id the other, and the helper's tone arrives through the ring.
    @Test func theControlFieldsWorkBetweenTwoProcesses() async throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        let file = try AudioRingFile.create(at: path)
        let control = file.control
        #expect(control.helperState == .notRunning && control.permission == .unknown && control.helperPID == 0)
        let helper = Process()
        helper.executableURL = TestSupport.testHost
        helper.arguments = ["--audio-ring-helper", path]
        try helper.run()
        defer { if helper.isRunning { helper.terminate() } }
        let pid = helper.processIdentifier
        #expect(await TestSupport.waitUntil(timeout: 10) { control.helperState == .idle && control.helperPID == pid },
                "\(file.status)")
        #expect(control.permission == .granted && control.errorCode == 0 && control.helperSequence >= 1)
        let reader = try AudioRingReader(path: path)
        #expect(reader.status.helperState == .idle, "a read-only reader sees the control fields too")
        control.setWanted(true)
        #expect(await TestSupport.waitUntil(timeout: 5) { control.helperState == .capturing }, "\(file.status)")
        #expect(await TestSupport.waitUntil(timeout: 5) { file.status.framesWritten > 9600 })
        let status = reader.status
        #expect(status.running && status.writerPID == pid && status.sampleRate == 48000 && status.wanted)
        #expect((status.secondsSinceLastWrite ?? 9) < 1)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: 1600 * 2)
        defer { buffer.deallocate() }
        let newest = reader.readNewest(1600, into: buffer)
        var peak: Float = 0
        for index in 0..<(newest.frames * 2) { peak = max(peak, abs(buffer[index])) }
        #expect(newest.frames == 1600 && abs(peak - 0.2512) < 0.01, "a 440 Hz tone at -12 dBFS: \(peak)")
        control.setWanted(false)
        #expect(await TestSupport.waitUntil(timeout: 5) { !helper.isRunning })
        #expect(helper.terminationStatus == 0)
        #expect(control.helperState == .notRunning && control.helperPID == 0 && !reader.status.running)
        #expect(control.wantedSequence == 2)
    }

    // MARK: The feeder of a host

    @Test func theFeederHandsOnTheRingWhileItRunsAndFollowsANewFile() async throws {
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("pcm.ring").path
        final class Count: @unchecked Sendable {
            let lock = NSLock()
            var frames = 0
            var rates: Set<Int> = []
        }
        let count = Count()
        let feeder = AudioRingFeeder(label: "test.feeder", measuresNewestPeak: true) { _, read in
            count.lock.withLock { count.frames += read.frames; count.rates.insert(read.sampleRate) }
        }
        // A hostile ring is refused with its reason, and the feeder keeps none.
        FileManager.default.createFile(atPath: path, contents: Data("not a ring".utf8))
        #expect(throws: AudioRingError.tooSmall(bytes: 10)) { try feeder.configure(ring: path, enabled: true) }
        #expect(!feeder.delivers)
        var file = try AudioRingFile.create(at: path)
        var pump = AudioRingPump(file: file, source: try AudioTestSource(signal: .tones(frequencies: [1000], dBFS: -6), sampleRate: 48000))
        pump.start()
        try feeder.configure(ring: path, enabled: true)
        // Not active (no scene plays): nothing is handed on.
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(count.lock.withLock { count.frames } == 0 && !feeder.statistics.reading)
        feeder.setActive(true)
        #expect(await TestSupport.waitUntil(timeout: 5) { feeder.statistics.frames > 9600 })
        #expect(abs(feeder.statistics.newestPeak - 0.501) < 0.01, "\(feeder.statistics)")
        // About real speed: a second brings about 48000 frames.
        let before = feeder.statistics.frames
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let perSecond = feeder.statistics.frames - before
        #expect(perSecond > 40000 && perSecond < 56000, "\(perSecond)")
        // The writer stops: the level falls to 0 within a quarter of a second.
        pump.stop()
        #expect(await TestSupport.waitUntil(timeout: 2) { feeder.statistics.newestPeak == 0 })
        // The agent makes a new ring at the same path: the feeder opens it within a second or so.
        file = try AudioRingFile.create(at: path, sampleRate: 44100)
        pump = AudioRingPump(file: file, source: try AudioTestSource(signal: .tones(frequencies: [1000], dBFS: -6), sampleRate: 44100))
        pump.start()
        #expect(await TestSupport.waitUntil(timeout: 5) { count.lock.withLock { count.rates.contains(44100) } }, "\(feeder.statistics)")
        // Paused, then switched off: nothing more.
        feeder.setActive(false)
        try await Task.sleep(nanoseconds: 100_000_000)
        let rested = count.lock.withLock { count.frames }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(count.lock.withLock { count.frames } == rested)
        try feeder.configure(ring: nil, enabled: false)
        #expect(!feeder.delivers && !feeder.statistics.reading)
        // A request that fails leaves no ring at all, not the one before.
        try feeder.configure(ring: path, enabled: true)
        #expect(feeder.delivers)
        #expect(throws: AudioRingError.self) { try feeder.configure(ring: root.appendingPathComponent("gone.ring").path, enabled: true) }
        #expect(!feeder.delivers && feeder.statistics.problem?.contains("does not exist") == true)
        pump.stop()
    }

    // MARK: Sources

    @Test func syntheticSourcesParseAndSoundAsWritten() throws {
        #expect(try AudioTestSignal.parse("off") == .off)
        #expect(try AudioTestSignal.parse("tone:95+760+3000@-12") == .tones(frequencies: [95, 760, 3000], dBFS: -12))
        #expect(try AudioTestSignal.parse("tone:440") == .tones(frequencies: [440], dBFS: -12))
        #expect(try AudioTestSignal.parse("sweep") == .sweep(dBFS: -12))
        #expect(try AudioTestSignal.parse("sweep@-3") == .sweep(dBFS: -3))
        #expect(try AudioTestSignal.parse("file:/x.wav") == .file(path: "/x.wav"))
        for bad in ["tone:", "tone:abc", "tone:-5", "tone:440@3", "file:x.wav", "noise", "tone:1+2+3+4+5+6+7+8+9+10+11+12+13+14+15+16+17"] {
            #expect(throws: AudioTestSignal.ParseError.self, "\(bad)") { try AudioTestSignal.parse(bad) }
        }
        #expect(AudioTestSignal.tones(frequencies: [1], dBFS: 0).sourceWord == "test-tone" && AudioTestSignal.off.sourceWord == "none")
        // A tone at -6 dBFS peaks at 0.501, the same on both sides.
        let source = try AudioTestSource(signal: .tones(frequencies: [1000], dBFS: -6), sampleRate: 48000)
        var buffer = [Float](repeating: 0, count: 4800 * 2)
        buffer.withUnsafeMutableBufferPointer { source.render(into: $0.baseAddress!, frames: 4800) }
        #expect(abs((buffer.max() ?? 0) - 0.501) < 0.002)
        #expect(stride(from: 0, to: buffer.count, by: 2).allSatisfy { buffer[$0] == buffer[$0 + 1] })
        #expect(throws: AudioTestSignal.ParseError.self) { try AudioTestSource(signal: .tones(frequencies: [30000], dBFS: 0), sampleRate: 48000) }
    }

    @Test func aWAVFileIsReadAndResampled() throws {
        // 16-bit mono at 24 kHz: a ramp.
        var wav = Data("RIFF".utf8)
        let samples = (0..<240).map { Int16($0 * 100) }
        func u32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        func u16(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(value).littleEndian) { Data($0) } }
        let parts: [Data] = [u32(36 + samples.count * 2), Data("WAVEfmt ".utf8), u32(16), u16(1), u16(1), u32(24000), u32(48000),
                             u16(2), u16(16), Data("data".utf8), u32(samples.count * 2)]
        for part in parts { wav.append(part) }
        for sample in samples { wav += withUnsafeBytes(of: sample.littleEndian) { Data($0) } }
        let sound = try WAVSound.parse(wav)
        #expect(sound.sampleRate == 24000 && sound.channels == 1 && sound.samples.count == 240)
        #expect(abs(sound.samples[10] - Float(1000) / 32768) < 1e-6)
        let stereo = sound.stereo(at: 48000)
        #expect(stereo.count == 480 * 2 && stereo[0] == stereo[1])
        #expect(abs(stereo[2 * 21] - (sound.samples[10] + sound.samples[11]) / 2) < 1e-6, "halfway between two samples")
        for bad in [Data(), Data("RIFF....WAVE".utf8), wav.prefix(20)] {
            #expect(throws: WAVSound.ReadError.self) { try WAVSound.parse(bad) }
        }
    }

    @Test func theResamplerKeepsTheFrequencyAcrossBlocks() throws {
        // 1 kHz at 44.1 kHz, in blocks of 441, to 48 kHz: 48 cycles in 48000 frames.
        let source = try AudioTestSource(signal: .tones(frequencies: [1000], dBFS: 0), sampleRate: 44100)
        let resampler = AudioLinearResampler(targetRate: 48000, maximumInputFrames: 441)
        var output: [Float] = []
        var block = [Float](repeating: 0, count: 441 * 2)
        for _ in 0..<100 {
            block.withUnsafeMutableBufferPointer { source.render(into: $0.baseAddress!, frames: 441) }
            block.withUnsafeBufferPointer { input in
                let converted = resampler.process(input.baseAddress!, frames: 441, rate: 44100)
                output += Array(UnsafeBufferPointer(start: converted.samples, count: converted.frames * 2))
            }
        }
        let frames = output.count / 2
        #expect(abs(frames - 48000) <= 2, "\(frames)")
        var crossings = 0
        for index in 1..<frames {
            let before: Float = output[(index - 1) * 2], now: Float = output[index * 2]
            if before < 0, now >= 0 { crossings += 1 }
        }
        #expect(abs(crossings - 1000) <= 1, "\(crossings)")
        // No jump at a block boundary: neighbouring samples of a 1 kHz sine at 48 kHz differ by at most 2π/48.
        var largestStep: Float = 0
        for index in 1..<frames {
            let step: Float = abs(output[index * 2] - output[(index - 1) * 2])
            largestStep = max(largestStep, step)
        }
        #expect(largestStep < 0.14, "\(largestStep)")
    }
}

/// A flag one thread sets and others read.
final class ManagedAtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool { lock.withLock { stored } }
    func set() { lock.withLock { stored = true } }
}
