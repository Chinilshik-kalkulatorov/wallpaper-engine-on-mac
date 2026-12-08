import Foundation
import IOSurface
import SceneHostKit
import Testing

enum WMSupport {
    /// The directory that holds the test bundle and the built executables.
    static let buildDirectory: URL = {
        if let override = ProcessInfo.processInfo.environment["SCENEHOST_BUILD_DIR"] {
            return URL(fileURLWithPath: override)
        }
        var info = Dl_info()
        if dladdr(#dsohandle, &info) != 0, let name = info.dli_fname {
            var url = URL(fileURLWithPath: String(cString: name))
            for _ in 0..<8 {
                url = url.deletingLastPathComponent()
                if FileManager.default.isExecutableFile(atPath: url.appendingPathComponent("driftglass-scenehost-wm").path) {
                    return url
                }
            }
        }
        return packageDirectory.appendingPathComponent(".build/debug")
    }()

    static let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static var host: URL { buildDirectory.appendingPathComponent("driftglass-scenehost-wm") }
    /// The development viewer of SceneHostKit, built into this package's build directory because
    /// the test target depends on it: a second, independent client process.
    static var viewer: URL { buildDirectory.appendingPathComponent("scenehost-view") }

    /// The fixtures of this package (see Fixtures/README.md).
    static let ownFixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true)
    /// The fixtures the mirage host is tested with. Shared on purpose: the two hosts are compared
    /// on the same items. Read only.
    static let sharedFixtures = packageDirectory.deletingLastPathComponent()
        .appendingPathComponent("SceneHostMirage/Tests/SceneHostMirageTests/Fixtures", isDirectory: true)

    static func fixture(_ name: String) -> URL {
        let own = ownFixtures.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: own.path) { return own }
        return sharedFixtures.appendingPathComponent(name, isDirectory: true)
    }

    /// A throw-away directory of ours, directly in the temporary directory (no shared parent
    /// folder that would stay behind, empty, after the last test removed its own). The caller
    /// removes it.
    static func makeScratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dg-scenehost-wm-tests-\(getpid())-\(UInt32.random(in: 0...UInt32.max))", isDirectory: true)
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

    static func text(of file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    static func processIsGone(_ pid: Int32) -> Bool {
        kill(pid, 0) != 0 && errno == ESRCH
    }

    /// `dg-synthetic` with another script on the tile's alpha.
    static func scripted(_ script: String, in scratch: URL, as newName: String) throws -> URL {
        try variant(of: "dg-synthetic", in: scratch, as: newName) { scene in
            var objects = try #require(scene["objects"] as? [[String: Any]])
            objects[1]["alpha"] = ["script": script, "value": 1]
            scene["objects"] = objects
        }
    }

    /// A copy of a fixture in `scratch` whose `scene.json` went through `change`.
    static func variant(of name: String, in scratch: URL, as newName: String,
                        change: (inout [String: Any]) throws -> Void) throws -> URL {
        let item = scratch.appendingPathComponent(newName, isDirectory: true)
        try FileManager.default.copyItem(at: fixture(name), to: item)
        let file = item.appendingPathComponent("scene.json")
        var scene = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        try change(&scene)
        try JSONSerialization.data(withJSONObject: scene).write(to: file)
        return item
    }
}

/// One delivered frame with the pixels a test asked for, read while the frame was held.
struct SceneSample: Sendable {
    var number: Int64
    var time: Double
    var width: Int
    var height: Int
    var renderMilliseconds: Double
    var gpuMilliseconds: Double
    var pixels: [PixelRGBA]
    /// When the test process got it (system uptime, seconds): for diagnostics of slow frames.
    var received: Double = ProcessInfo.processInfo.systemUptime
}

final class SceneRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var points: [(Int, Int)]
    private var sampleList: [SceneSample] = []
    private var frameCount = 0
    private var statsList: [StatsEvent] = []
    /// When each `stats` line arrived (system uptime), in the order of `stats`.
    private var statsReceivedList: [Double] = []
    private var logList: [String] = []
    private var errorList: [String] = []
    private var exitValue: SceneHostExit?
    /// When false, frames are counted and not stored (the 10,000-frame run).
    var keepsSamples = true

    init(points: [(Int, Int)] = []) { self.points = points }

    var samples: [SceneSample] { lock.withLock { sampleList } }
    var frames: Int { lock.withLock { frameCount } }
    var stats: [StatsEvent] { lock.withLock { statsList } }
    var statsReceived: [Double] { lock.withLock { statsReceivedList } }
    var logs: [String] { lock.withLock { logList } }
    var errors: [String] { lock.withLock { errorList } }
    var exit: SceneHostExit? { lock.withLock { exitValue } }
    func clear() { lock.withLock { sampleList = []; statsList = []; statsReceivedList = [] } }
    func setPoints(_ new: [(Int, Int)]) { lock.withLock { points = new; sampleList = [] } }

    func attach(to client: SceneHostClient) {
        client.onFrame = { [self] frame in
            let (wanted, keep) = lock.withLock { (points, keepsSamples) }
            let pixels = wanted.map { SceneSurface.pixel(frame.surface, x: $0.0, y: $0.1) ?? PixelRGBA(1, 2, 3, 4) }
            let sample = SceneSample(number: frame.number, time: frame.sceneTime, width: frame.width, height: frame.height,
                                     renderMilliseconds: frame.renderMilliseconds, gpuMilliseconds: frame.gpuMilliseconds, pixels: pixels)
            lock.withLock {
                frameCount += 1
                if keep { sampleList.append(sample) } else { sampleList = [sample] }
            }
        }
        client.onStats = { [self] stats in
            let now = ProcessInfo.processInfo.systemUptime
            lock.withLock { statsList.append(stats); statsReceivedList.append(now) }
        }
        client.onLog = { [self] _, text in lock.withLock { logList.append(text) } }
        client.onError = { [self] text in lock.withLock { errorList.append(text) } }
        client.onExit = { [self] exit in lock.withLock { exitValue = exit } }
    }
}

/// A started host with its scratch directory (cache and storage inside it).
struct WMSession {
    var client: SceneHostClient
    var recorder: SceneRecorder
    var scratch: URL
    var cache: URL { scratch.appendingPathComponent("cache") }
    var storage: URL { scratch.appendingPathComponent("storage") }
    /// What the host wrote to standard error so far (its own notes and the engine's log).
    var hostLog: String { WMSupport.text(of: logFile) }
    var logFile: URL { scratch.appendingPathComponent("host-stderr.log") }

    func parameters(_ fixture: String, width: Int = 1280, height: Int = 720, fps: Double = 30,
                    properties: [String: JSONValue] = [:], muted: Bool = true) -> LoadParameters {
        LoadParameters(item: WMSupport.fixture(fixture).path, assets: nil, width: width, height: height, fps: fps,
                       properties: properties, cacheDirectory: cache.path, storageDirectory: storage.path, muted: muted)
    }

    /// Waits for `count` new frames and returns them.
    func frames(_ count: Int, timeout: TimeInterval = 20) async throws -> [SceneSample] {
        recorder.clear()
        let recorder = recorder
        let arrived = await WMSupport.waitUntil(timeout: timeout) { recorder.samples.count >= count }
        try #require(arrived, "only \(recorder.samples.count) of \(count) frames arrived in \(timeout) s; host: \(String(describing: recorder.exit)); errors: \(recorder.errors)")
        return recorder.samples
    }

    /// Why a load failed, or "(loaded)".
    func failure(_ parameters: LoadParameters) async -> String {
        do {
            _ = try await client.load(parameters)
            return "(loaded)"
        } catch SceneHostClientError.loadFailed(let event) {
            return event.error ?? "(no text)"
        } catch {
            return "unexpected: \(error)"
        }
    }
}

/// Starts the host and hands a session to the body. The host is always ended and the scratch
/// directory removed.
func withWMHost(points: [(Int, Int)] = [], arguments: [String] = [],
                configure: (inout SceneHostClient.Configuration) -> Void = { _ in },
                _ body: (WMSession) async throws -> Void) async throws {
    let scratch = try WMSupport.makeScratch()
    defer { try? FileManager.default.removeItem(at: scratch) }
    var configuration = SceneHostClient.Configuration(executable: WMSupport.host)
    configuration.arguments = arguments
    configuration.standardErrorFile = scratch.appendingPathComponent("host-stderr.log")
    configure(&configuration)
    let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.wm"))
    let recorder = SceneRecorder(points: points)
    recorder.attach(to: client)
    do {
        _ = try await client.start()
        try await body(WMSession(client: client, recorder: recorder, scratch: scratch))
    } catch {
        await client.terminate()
        throw error
    }
    await client.terminate()
}

/// The colours of the synthetic scene, computed from its shaders (the same computation the
/// mirage host's tests use).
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
