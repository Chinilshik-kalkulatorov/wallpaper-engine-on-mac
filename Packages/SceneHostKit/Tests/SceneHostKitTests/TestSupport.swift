import Foundation
import IOSurface
import SceneHostKit
import Testing

/// Where the built executables of this package are, and scratch directories for the tests.
enum TestSupport {
    /// The directory that holds the test bundle, which is also where SwiftPM puts the executables.
    static let buildDirectory: URL = {
        if let override = ProcessInfo.processInfo.environment["SCENEHOST_BUILD_DIR"] {
            return URL(fileURLWithPath: override)
        }
        // The image that contains this code: <build>/<Name>PackageTests.xctest/Contents/MacOS/<Name>PackageTests
        var info = Dl_info()
        if dladdr(#dsohandle, &info) != 0, let name = info.dli_fname {
            var url = URL(fileURLWithPath: String(cString: name))
            for _ in 0..<8 {
                url = url.deletingLastPathComponent()
                if FileManager.default.isExecutableFile(atPath: url.appendingPathComponent("scenehost-test").path) {
                    return url
                }
            }
        }
        // Fallback: the default scratch path next to the sources.
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/debug")
    }()

    static var testHost: URL { buildDirectory.appendingPathComponent("scenehost-test") }
    static var viewer: URL { buildDirectory.appendingPathComponent("scenehost-view") }

    /// A scratch directory with an item folder inside. The caller removes it.
    static func makeScratch() throws -> (root: URL, item: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dg-shk-\(getpid())-\(UInt32.random(in: 0...UInt32.max))", isDirectory: true)
        let item = root.appendingPathComponent("item", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data(#"{"type":"scene","file":"scene.json","title":"test item"}"#.utf8)
            .write(to: item.appendingPathComponent("project.json"))
        return (root, item)
    }

    static func configuration(faults: [String] = [], extra: [String] = []) -> SceneHostClient.Configuration {
        var configuration = SceneHostClient.Configuration(executable: testHost)
        configuration.arguments = faults.flatMap { ["--fault", $0] } + extra
        return configuration
    }

    /// Polls until the condition holds. Returns false on timeout.
    static func waitUntil(timeout: TimeInterval, _ condition: @Sendable () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    /// True when no process with this id exists any more (not even as a zombie).
    static func processIsGone(_ pid: Int32) -> Bool {
        kill(pid, 0) != 0 && errno == ESRCH
    }
}

/// What a test saw of one frame, sampled while the frame was being delivered.
struct FrameSample: Sendable {
    var number: Int64
    var time: Double
    var generation: Int
    var surfaceIndex: Int
    var width: Int
    var height: Int
    var gpuMilliseconds: Double
    /// Centre-ish pixels of the four quarters (top-left, top-right, bottom-left, bottom-right),
    /// taken at columns the moving bar of the test pattern is not on.
    var quarters: [PixelRGBA]
    /// Left edge of the black bar, found by scanning row 2.
    var barX: Int?
    var extra: [PixelRGBA]
}

/// Collects everything a client reports, for assertions.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var frameList: [FrameSample] = []
    private var statsList: [StatsEvent] = []
    private var logList: [String] = []
    private var errorList: [String] = []
    private var exitValue: SceneHostExit?
    private var extraPoints: [(Int, Int)] = []
    /// Called inside the frame handler, for tests that need to do something while a frame is held.
    private var frameHook: (@Sendable (SceneFrame) -> Void)?

    var frames: [FrameSample] { lock.withLock { frameList } }
    var stats: [StatsEvent] { lock.withLock { statsList } }
    var logs: [String] { lock.withLock { logList } }
    var errors: [String] { lock.withLock { errorList } }
    var exit: SceneHostExit? { lock.withLock { exitValue } }

    func sampleAlso(_ points: [(Int, Int)]) { lock.withLock { extraPoints = points } }
    func setFrameHook(_ hook: (@Sendable (SceneFrame) -> Void)?) { lock.withLock { frameHook = hook } }
    func clearFrames() { lock.withLock { frameList = [] } }
    func clearStats() { lock.withLock { statsList = [] } }

    func attach(to client: SceneHostClient) {
        client.onFrame = { [self] frame in record(frame) }
        client.onStats = { [self] stats in lock.withLock { statsList.append(stats) } }
        client.onLog = { [self] _, text in lock.withLock { logList.append(text) } }
        client.onError = { [self] text in lock.withLock { errorList.append(text) } }
        client.onExit = { [self] exit in lock.withLock { exitValue = exit } }
    }

    /// Where the test pattern's bar is for a frame number (see scenehost-test).
    static func expectedBarX(frame: Int64, width: Int) -> Int {
        Int(frame * 4) % max(1, width - 8)
    }

    private func record(_ frame: SceneFrame) {
        let width = frame.width, height = frame.height
        let bar = Recorder.findBar(frame.surface)
        // Two candidate columns per half; take the one that is clear of the bar.
        func column(_ a: Int, _ b: Int) -> Int {
            guard let bar else { return a }
            return (a >= bar - 2 && a < bar + 10) ? b : a
        }
        let left = column(width / 8, width * 3 / 8), right = column(width * 5 / 8, width * 7 / 8)
        let top = height / 4, bottom = height * 3 / 4
        let quarters = [(left, top), (right, top), (left, bottom), (right, bottom)].map {
            SceneSurface.pixel(frame.surface, x: $0.0, y: $0.1) ?? PixelRGBA(1, 2, 3, 4)
        }
        let (points, hook) = lock.withLock { (extraPoints, frameHook) }
        let extra = points.map { SceneSurface.pixel(frame.surface, x: $0.0, y: $0.1) ?? PixelRGBA(1, 2, 3, 4) }
        let sample = FrameSample(number: frame.number, time: frame.sceneTime, generation: frame.generation,
                                 surfaceIndex: frame.surfaceIndex, width: width, height: height,
                                 gpuMilliseconds: frame.gpuMilliseconds, quarters: quarters, barX: bar, extra: extra)
        lock.withLock { frameList.append(sample) }
        hook?(frame)
    }

    /// Left edge of the first run of black pixels in row 2, or nil.
    static func findBar(_ surface: IOSurfaceRef) -> Int? {
        guard IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let width = IOSurfaceGetWidth(surface)
        guard IOSurfaceGetHeight(surface) > 2 else { return nil }
        let row = IOSurfaceGetBaseAddress(surface).advanced(by: 2 * IOSurfaceGetBytesPerRow(surface))
            .assumingMemoryBound(to: UInt32.self)
        for x in 0..<width where row[x] & 0x00FF_FFFF == 0 { return x }
        return nil
    }
}

/// Starts a client on the test host, loads the scratch item and hands both to the body.
/// The host is always ended and the scratch directory removed.
func withLoadedHost(faults: [String] = [], extra: [String] = [], width: Int = 256, height: Int = 160, fps: Double = 60,
                    transport: SurfaceTransportKind = .machRendezvous,
                    properties: [String: JSONValue] = [:],
                    configure: (inout SceneHostClient.Configuration) -> Void = { _ in },
                    _ body: (SceneHostClient, Recorder, LoadedEvent, URL) async throws -> Void) async throws {
    let scratch = try TestSupport.makeScratch()
    defer { try? FileManager.default.removeItem(at: scratch.root) }
    var configuration = TestSupport.configuration(faults: faults, extra: extra)
    configuration.transport = transport
    configure(&configuration)
    let client = SceneHostClient(configuration: configuration, deliveryQueue: DispatchQueue(label: "test.delivery"))
    let recorder = Recorder()
    recorder.attach(to: client)
    do {
        _ = try await client.start()
        let loaded = try await client.load(LoadParameters(item: scratch.item.path, assets: nil, width: width,
                                                          height: height, fps: fps, properties: properties))
        try await body(client, recorder, loaded, scratch.item)
    } catch {
        await client.terminate()
        throw error
    }
    await client.terminate()
}

let red = PixelRGBA(255, 0, 0), green = PixelRGBA(0, 255, 0), blue = PixelRGBA(0, 0, 255), white = PixelRGBA(255, 255, 255)
