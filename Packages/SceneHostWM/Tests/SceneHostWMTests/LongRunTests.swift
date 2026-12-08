import CoreGraphics
import Foundation
import ImageIO
import SceneHostKit
import Testing

/// The long run, and the host under a second client: scenehost-view as its own process.
extension WMHostTests {

    /// 10,000 frames at the highest rate of the protocol: the host's Mach port rights do not
    /// grow (no port moves per frame), its footprint is stable, and nothing fails.
    /// The host counts its own port names (`--report-ports`), because no other process may.
    @Test func tenThousandFramesLeakNoPortsAndNoMemory() async throws {
        try await withWMHost(points: [(160, 25)], arguments: ["--report-ports", "2"]) { session in
            let recorder = session.recorder
            recorder.keepsSamples = false
            let loaded = try await session.client.load(session.parameters("dg-synthetic", width: 320, height: 180, fps: 240))
            #expect(loaded.ok)
            @Sendable func ports() -> [Int] {
                recorder.logs.compactMap { line -> Int? in
                    guard let range = line.range(of: "mach ports: total=") else { return nil }
                    return Int(line[range.upperBound...].prefix { $0.isNumber })
                }
            }
            // Warm-up: the first thousand frames (pipelines, pools and caches fill once).
            #expect(await WMSupport.waitUntil(timeout: 60) { (recorder.stats.last?.frames ?? 0) >= 1000 && !ports().isEmpty })
            let portsAtStart = try #require(ports().last)
            let footprintAtStart = try #require(recorder.stats.last).footprint
            let statsAtStart = recorder.stats.count
            let started = Date()

            #expect(await WMSupport.waitUntil(timeout: 240) { (recorder.stats.last?.frames ?? 0) >= 11_000 || recorder.exit != nil },
                    "frames so far: \(recorder.stats.last?.frames ?? 0)")
            #expect(recorder.exit == nil, "\(String(describing: recorder.exit))")
            let last = try #require(recorder.stats.last)
            let seconds = Date().timeIntervalSince(started)
            let portsAtEnd = try #require(ports().last)
            // A port moved per frame would add thousands of names over these 10,000 frames. A
            // few come and go with the worker threads of the system's queues (each thread holds a
            // port): the coordinator's run of 2026-11-28 read 74 at the start and 75 at the end,
            // with 74 to 81 on the way, so equality was luck. Four names of slack keep the test
            // about leaks.
            #expect(portsAtEnd <= portsAtStart + 4, "Mach port names: \(portsAtStart) after 1,000 frames, \(portsAtEnd) after \(last.frames); all reports: \(ports())")
            let growth = Int64(last.footprint) - Int64(footprintAtStart)
            #expect(growth < 6 << 20, "footprint: \(footprintAtStart) after 1,000 frames, \(last.footprint) after \(last.frames) (\(growth) bytes more)")
            let running = recorder.stats.dropFirst(statsAtStart)
            #expect(running.allSatisfy { $0.fps > 100 }, "frames per second while it ran: \(running.map { Int($0.fps) }) over \(seconds) s")
            #expect(recorder.errors.isEmpty, "\(recorder.errors)")
            #expect(!recorder.logs.contains { $0.contains("frames per second of the") }, "not reported as slow: \(recorder.logs.filter { !$0.contains("mach ports") })")
            // The picture is still the scene, at the clock the host reports.
            let sample = try #require(recorder.samples.last)
            if SyntheticScene.awayFromWrap([sample]).count == 1 {
                #expect(sample.pixels[0].isClose(to: SyntheticScene.backdrop(x: 160, y: 25, time: sample.time, width: 320, height: 180), tolerance: 2),
                        "\(sample.pixels[0]) at \(sample.time) s")
            }
            print("MEASURED tenThousandFrames: \(last.frames) frames, \(last.frames - 1000) of them in about \(Int(seconds)) s; Mach port names \(portsAtStart) -> \(portsAtEnd) (all reports: \(Set(ports()).sorted())); footprint \(footprintAtStart) -> \(last.footprint) bytes; skipped \(last.skipped); fps per stats line min \(Int(running.map(\.fps).min() ?? 0)) max \(Int(running.map(\.fps).max() ?? 0)); client statistics \(session.client.statistics)")
            // The host skipped what it could not place and said so; it did not queue.
            #expect(last.skipped >= 0 && last.frames >= 11_000)
        }
    }

    /// Forty loads in one host, two scenes in turn (a resize is a load too): the footprint
    /// settles, and so do the host's Mach receive rights. Every load builds a new engine scene
    /// object, a new pool, a new layer and new Metal textures and lets the old ones go. (Before
    /// the host committed its Core Animation transactions, every `CAMetalLayer` it had made
    /// stayed alive, each with an IOSurface notification port: one receive right more per load
    /// until the scene was unloaded and the thread ended; 36 after one load, 82 after 51.)
    @Test func manyLoadsInOneHostDoNotPileUp() async throws {
        try await withWMHost(arguments: ["--report-ports", "1"]) { session in
            let recorder = session.recorder
            recorder.keepsSamples = false
            /// The receive rights of the newest report, once a report newer than `count` is there.
            @Sendable func receiveRights() -> [Int] {
                recorder.logs.compactMap { line -> Int? in
                    guard line.contains("mach ports:"), let range = line.range(of: "receive=") else { return nil }
                    return Int(line[range.upperBound...].prefix { $0.isNumber })
                }
            }
            func freshReport() async throws -> Int {
                let known = receiveRights().count
                // Two reports on: the first may have been taken before the last load settled.
                try #require(await WMSupport.waitUntil(timeout: 8) { receiveRights().count >= known + 2 }, "no port report")
                return try #require(receiveRights().last)
            }
            var footprints: [UInt64] = []
            var early = 0
            for round in 0..<40 {
                let loaded = try await session.client.load(session.parameters(round % 2 == 0 ? "dg-synthetic" : "dg-corners", width: 640, height: 360))
                #expect(loaded.ok)
                let frames = recorder.frames
                #expect(await WMSupport.waitUntil(timeout: 10) { recorder.frames >= frames + 3 }, "round \(round)")
                let pid = try #require(session.client.hostPID)
                footprints.append(try #require(ProcessMetrics.usage(pid: pid)).physicalFootprint)
                if round == 4 { early = try await freshReport() }
            }
            let late = try await freshReport()
            #expect(late - early < 12, "Mach receive rights after 5 loads: \(early), after 40: \(late); all reports: \(receiveRights())")
            let earlyFootprint = footprints[5..<10].max() ?? 0, lateFootprint = footprints[35..<40].max() ?? 0
            #expect(Int64(lateFootprint) - Int64(earlyFootprint) < 12 << 20, "footprint after loads 6 to 10: \(earlyFootprint), after loads 36 to 40: \(lateFootprint); all: \(footprints.map { $0 >> 20 })")
            #expect(recorder.exit == nil)
            print("MEASURED manyLoads: footprint in MiB after each of 40 loads: \(footprints.map { $0 >> 20 }); Mach receive rights after 5 loads \(early), after 40 loads \(late)")
        }
    }

    // MARK: scenehost-view

    private func pixel(of image: CGImage, x: Int, y: Int) -> PixelRGBA? {
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Draw the image so that pixel (x, y from the top) lands on the context's only pixel.
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return PixelRGBA(bytes[0], bytes[1], bytes[2], bytes[3])
    }

    /// The development viewer drives this host like any other: it writes frame 30 as a PNG with
    /// the scene's pixels, and reports the load.
    @Test func theViewerCapturesAFrameAsPNG() async throws {
        let scratch = try WMSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let png = scratch.appendingPathComponent("frame.png")
        let process = Process()
        process.executableURL = WMSupport.viewer
        process.arguments = ["--host", WMSupport.host.path, "--item", WMSupport.fixture("dg-synthetic").path, "--size", "1280x720",
                             "--fps", "30", "--frames", "30", "--png", png.path, "--cache", scratch.appendingPathComponent("cache").path,
                             "--property", "tilecolor=0 0 1"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        let collected = Collected()
        pipe.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
        #expect(await WMSupport.waitUntil(timeout: 60) { !process.isRunning }, "the viewer did not end: \(collected.text)")
        pipe.fileHandleForReading.readabilityHandler = nil
        #expect(process.terminationStatus == 0, "\(collected.text)")
        let text = collected.text
        #expect(text.contains("host: wm a27c032+driftglass.6"), "\(text)")
        #expect(text.contains("load: ok") && text.contains("layers built: 2 of 2"), "\(text)")
        #expect(text.contains("tilecolor (color) = \"0 0 1\""), "\(text)")

        let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1280 && image.height == 720)
        let backdrop = try #require(pixel(of: image, x: 640, y: 100)), tile = try #require(pixel(of: image, x: 320, y: 540))
        #expect(backdrop.red == 128 && backdrop.green == 36, "\(backdrop)")
        #expect(tile.red == 32 && tile.green == 96, "the blue tile over the backdrop: \(tile)")
        // Frame 30 at 30 frames per second is about one second in: blue is near a quarter.
        #expect(backdrop.blue > 40 && backdrop.blue < 90, "\(backdrop)")
    }

    /// The proof that a dead client leaves no host behind: the viewer is killed with SIGKILL,
    /// nothing tells the host to quit, its standard input simply closes. The host leaves and
    /// takes its temporary directory with it.
    @Test func killingTheClientEndsTheHost() async throws {
        let scratch = try WMSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cache = scratch.appendingPathComponent("cache")
        let process = Process()
        process.executableURL = WMSupport.viewer
        process.arguments = ["--host", WMSupport.host.path, "--item", WMSupport.fixture("dg-synthetic").path, "--size", "640x360",
                             "--fps", "30", "--frames", "100000000", "--timeout", "120", "--cache", cache.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }

        let collected = Collected()
        pipe.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
        #expect(await WMSupport.waitUntil(timeout: 30) { collected.text.contains("load: ok") }, "\(collected.text)")
        pipe.fileHandleForReading.readabilityHandler = nil
        let text = collected.text
        let match = try #require(text.range(of: #"pid (\d+)"#, options: .regularExpression))
        let hostPID = try #require(Int32(text[match].dropFirst(4)))
        #expect(!WMSupport.processIsGone(hostPID))
        let temporary = cache.appendingPathComponent("tmp-\(hostPID)")
        #expect(FileManager.default.fileExists(atPath: temporary.path))
        try await Task.sleep(nanoseconds: 700_000_000)

        kill(process.processIdentifier, SIGKILL)
        #expect(await WMSupport.waitUntil(timeout: 10) { !process.isRunning }, "the viewer did not end")
        #expect(await WMSupport.waitUntil(timeout: 3) { WMSupport.processIsGone(hostPID) }, "host \(hostPID) outlived its client")
        #expect(!FileManager.default.fileExists(atPath: temporary.path), "the host removed its temporary directory on the way out")
    }
}

/// Text that a readability handler collects from another thread.
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ more: Data) { lock.withLock { data.append(more) } }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
