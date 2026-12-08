import Foundation
import IOSurface
import SceneHostKit
import Testing

enum MirageSupport {
    /// The directory that holds the test bundle and the built host.
    static let buildDirectory: URL = {
        if let override = ProcessInfo.processInfo.environment["SCENEHOST_BUILD_DIR"] {
            return URL(fileURLWithPath: override)
        }
        var info = Dl_info()
        if dladdr(#dsohandle, &info) != 0, let name = info.dli_fname {
            var url = URL(fileURLWithPath: String(cString: name))
            for _ in 0..<8 {
                url = url.deletingLastPathComponent()
                if FileManager.default.isExecutableFile(atPath: url.appendingPathComponent("driftglass-scenehost-mirage").path) {
                    return url
                }
            }
        }
        return packageDirectory.appendingPathComponent(".build/debug")
    }()

    static let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static var host: URL { buildDirectory.appendingPathComponent("driftglass-scenehost-mirage") }

    static func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)", isDirectory: true)
    }

    /// The vendored engine, for comparing the embedded assets with their origin.
    static var vendoredEngine: URL {
        packageDirectory.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("vendor/mirage")
    }

    static func makeScratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dg-shm-\(getpid())-\(UInt32.random(in: 0...UInt32.max))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func waitUntil(timeout: TimeInterval, _ condition: @Sendable () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    static func processIsGone(_ pid: Int32) -> Bool {
        kill(pid, 0) != 0 && errno == ESRCH
    }
}

/// One delivered frame with the pixels a test asked for, read while the frame was held.
struct SceneSample: Sendable {
    var number: Int64
    var time: Double
    var width: Int
    var height: Int
    var gpuMilliseconds: Double
    var pixels: [PixelRGBA]
}

final class SceneRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var points: [(Int, Int)]
    private var sampleList: [SceneSample] = []
    private var statsList: [StatsEvent] = []
    private var logList: [String] = []
    private var exitValue: SceneHostExit?

    init(points: [(Int, Int)] = []) { self.points = points }

    var samples: [SceneSample] { lock.withLock { sampleList } }
    var stats: [StatsEvent] { lock.withLock { statsList } }
    var logs: [String] { lock.withLock { logList } }
    var exit: SceneHostExit? { lock.withLock { exitValue } }
    func clear() { lock.withLock { sampleList = []; statsList = [] } }
    func setPoints(_ new: [(Int, Int)]) { lock.withLock { points = new; sampleList = [] } }

    func attach(to client: SceneHostClient) {
        client.onFrame = { [self] frame in
            let wanted = lock.withLock { points }
            let pixels = wanted.map { SceneSurface.pixel(frame.surface, x: $0.0, y: $0.1) ?? PixelRGBA(1, 2, 3, 4) }
            let sample = SceneSample(number: frame.number, time: frame.sceneTime, width: frame.width, height: frame.height,
                                     gpuMilliseconds: frame.gpuMilliseconds, pixels: pixels)
            lock.withLock { sampleList.append(sample) }
        }
        client.onStats = { [self] stats in lock.withLock { statsList.append(stats) } }
        client.onLog = { [self] _, text in lock.withLock { logList.append(text) } }
        client.onExit = { [self] exit in lock.withLock { exitValue = exit } }
    }
}

/// A started mirage host with its scratch directory (cache and storage inside it).
struct MirageSession {
    var client: SceneHostClient
    var recorder: SceneRecorder
    var scratch: URL
    var cache: URL { scratch.appendingPathComponent("cache") }
    var storage: URL { scratch.appendingPathComponent("storage") }

    func parameters(_ fixture: String, width: Int = 1280, height: Int = 720, fps: Double = 30,
                    properties: [String: JSONValue] = [:], muted: Bool = true) -> LoadParameters {
        LoadParameters(item: MirageSupport.fixture(fixture).path, assets: nil, width: width, height: height, fps: fps,
                       properties: properties, cacheDirectory: cache.path, storageDirectory: storage.path, muted: muted)
    }

    /// Waits for `count` new frames and returns them.
    func frames(_ count: Int, timeout: TimeInterval = 20) async throws -> [SceneSample] {
        recorder.clear()
        let recorder = recorder
        let arrived = await MirageSupport.waitUntil(timeout: timeout) { recorder.samples.count >= count }
        try #require(arrived, "only \(recorder.samples.count) of \(count) frames arrived in \(timeout) s; host: \(String(describing: recorder.exit))")
        return recorder.samples
    }
}

/// Starts the mirage host and hands a session to the body. The host is always ended and the
/// scratch directory removed.
func withMirageHost(points: [(Int, Int)] = [],
                    configure: (inout SceneHostClient.Configuration) -> Void = { _ in },
                    _ body: (MirageSession) async throws -> Void) async throws {
    let scratch = try MirageSupport.makeScratch()
    defer { try? FileManager.default.removeItem(at: scratch) }
    var configuration = SceneHostClient.Configuration(executable: MirageSupport.host)
    configure(&configuration)
    let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.mirage"))
    let recorder = SceneRecorder(points: points)
    recorder.attach(to: client)
    do {
        _ = try await client.start()
        try await body(MirageSession(client: client, recorder: recorder, scratch: scratch))
    } catch {
        await client.terminate()
        throw error
    }
    await client.terminate()
}

/// The colours of the synthetic scene, computed from its shaders.
///
/// Backdrop: red = u, green = v, blue = fract(time / 4), with u and v taken at the pixel centre
/// of a 1280x720 picture and v = 0 at the TOP. The tile covers x 120..<520, y 420..<660 and is
/// blended half and half over the backdrop.
enum SyntheticScene {
    static func channel(_ value: Double) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
    static func fraction(_ time: Double) -> Double { (time * 0.25).truncatingRemainder(dividingBy: 1) }

    static func backdrop(x: Int, y: Int, time: Double, width: Int = 1280, height: Int = 720) -> PixelRGBA {
        PixelRGBA(channel((Double(x) + 0.5) / Double(width)), channel((Double(y) + 0.5) / Double(height)), channel(fraction(time)))
    }

    static func tile(x: Int, y: Int, time: Double, colour: (Double, Double, Double) = (1, 0.5, 0), alpha: Double = 0.5) -> PixelRGBA {
        let u = (Double(x) + 0.5) / 1280, v = (Double(y) + 0.5) / 720
        return PixelRGBA(channel(colour.0 * alpha + u * (1 - alpha)), channel(colour.1 * alpha + v * (1 - alpha)),
                         channel(colour.2 * alpha + fraction(time) * (1 - alpha)))
    }

    /// Frames whose blue is not within a step of the wrap from 255 back to 0.
    static func awayFromWrap(_ samples: [SceneSample]) -> [SceneSample] {
        samples.filter { fraction($0.time) > 0.02 && fraction($0.time) < 0.98 }
    }
}
