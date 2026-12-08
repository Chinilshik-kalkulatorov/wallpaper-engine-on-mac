import AppKit
import Darwin
import Foundation
import IOSurface
import QuartzCore
import SceneHostKit
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// Where the executables the scene tests start are.
enum TestBinaries {
    /// The directory that holds the test bundle, which is also where SwiftPM puts the executables
    /// of this package and the test host of SceneHostKit (a dependency of the test target).
    static let buildDirectory: URL = {
        var info = Dl_info()
        if dladdr(#dsohandle, &info) != 0, let name = info.dli_fname {
            var url = URL(fileURLWithPath: String(cString: name))
            for _ in 0..<8 {
                url = url.deletingLastPathComponent()
                if FileManager.default.isExecutableFile(atPath: url.appendingPathComponent("driftglass-agent").path) {
                    return url
                }
            }
        }
        return packageDirectory.appendingPathComponent(".build/debug")
    }()

    static let packageDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static var repository: URL { packageDirectory.deletingLastPathComponent().deletingLastPathComponent() }

    /// The agent as SwiftPM builds it.
    static var builtAgent: URL { buildDirectory.appendingPathComponent("driftglass-agent") }

    /// The process name of every agent the tests start (review of increment 9).
    static let agentName = "driftglass-agent-test"

    /// The agent the tests start: `driftglass-agent-test`, a hard link to the built agent next to
    /// it (the same file, so it finds what lies next to it just as well).
    ///
    /// Why another name: an agent takes a WebKit helper for its own when the helper's Launch
    /// Services name starts with its own process name ("driftglass-agent Web Content"), and a page
    /// whose process hangs gets that process ended (`WebKitProcesses`). A test agent named
    /// `driftglass-agent` could take the web content process of the owner's installed agent for
    /// its own while both start a web page and end it. Named `driftglass-agent-test`, its helpers
    /// are "driftglass-agent-test Web Content", which the owner's agent's prefix
    /// "driftglass-agent " does not match and the other way round. Its WebKit folders are
    /// `~/Library/WebKit/driftglass-agent-test` too, so `--remove-web-data` of a test never empties
    /// a folder the owner's agent uses.
    ///
    /// The link is made anew whenever it is not the built file (after a build replaced it). If
    /// no link can be made the tests stop at their first agent, with the reason.
    static let agent: URL = {
        let built = builtAgent
        let named = buildDirectory.appendingPathComponent(agentName)
        var builtInfo = stat(), namedInfo = stat()
        guard stat(built.path, &builtInfo) == 0 else { return named }
        if stat(named.path, &namedInfo) == 0, namedInfo.st_ino == builtInfo.st_ino, namedInfo.st_dev == builtInfo.st_dev {
            return named
        }
        // A stale link (an older build) or anything else under that name in the build folder.
        if lstat(named.path, &namedInfo) == 0 { unlink(named.path) }
        if link(built.path, named.path) != 0 {
            let reason = String(cString: strerror(errno))
            print("NOTE the test agent \(named.path) could not be made (\(reason)): the tests that start an agent will fail")
        }
        return named
    }()
    static var client: URL { buildDirectory.appendingPathComponent("driftglassctl") }
    /// The engine-less host of SceneHostKit with its switches to misbehave.
    static var testHost: URL { buildDirectory.appendingPathComponent("scenehost-test") }

    /// The mirage host is built by its own package (its engine has a module called WEKit, like
    /// ours, so it cannot be a dependency of this one): `tools/swift-test.sh Packages/SceneHostMirage`
    /// builds it. `DRIFTGLASS_TEST_MIRAGE_HOST` names another one.
    static var mirageHost: URL {
        if let override = ProcessInfo.processInfo.environment["DRIFTGLASS_TEST_MIRAGE_HOST"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return repository.appendingPathComponent("Packages/SceneHostMirage/.build/debug/driftglass-scenehost-mirage")
    }

    static var mirageAvailable: Bool { FileManager.default.isExecutableFile(atPath: mirageHost.path) }
    static let mirageMissing: Comment = "needs the mirage host: build it with `tools/swift-test.sh Packages/SceneHostMirage` first"

    /// The synthetic scenes of the mirage host's own tests (our files, not Wallpaper Engine content).
    static func mirageFixture(_ name: String) -> URL {
        repository.appendingPathComponent("Packages/SceneHostMirage/Tests/SceneHostMirageTests/Fixtures/\(name)", isDirectory: true)
    }

    /// Host processes of the test host that are children of this process.
    static func hostsOfThisProcess() -> [Int32] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-P", String(getpid()), "scenehost-test"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { Int32($0) }
    }

    static func processIsGone(_ pid: Int32) -> Bool {
        kill(pid, 0) != 0 && errno == ESRCH
    }
}

/// Polls until the condition holds. Returns false on timeout.
@MainActor
func sceneWait(timeout: TimeInterval = 10, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
}

struct RGB: Equatable, CustomStringConvertible {
    var red: Int
    var green: Int
    var blue: Int

    init(_ red: Int, _ green: Int, _ blue: Int) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    var description: String { "(\(red), \(green), \(blue))" }

    func isClose(to other: RGB, tolerance: Int = 6) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance && abs(blue - other.blue) <= tolerance
    }

    static let red = RGB(255, 0, 0), green = RGB(0, 255, 0), blue = RGB(0, 0, 255), white = RGB(255, 255, 255)
    static let yellow = RGB(255, 255, 0), cyan = RGB(0, 255, 255), black = RGB(0, 0, 0)
}

/// What a scene renderer has in its layers, read without a window.
@MainActor
struct SceneLayers {
    let container: CALayer

    init(_ renderer: SceneRenderer) throws {
        guard case .layer(let layer) = renderer.presentation else { throw Missing(description: "a scene renderer presents a layer") }
        container = layer
    }

    struct Missing: Error, CustomStringConvertible { let description: String }

    var surfaceLayer: SceneSurfaceLayer? { container.sublayers?.compactMap { $0 as? SceneSurfaceLayer }.first }
    var pictureLayer: CALayer? { container.sublayers?.first { !($0 is SceneSurfaceLayer) } }

    /// The surface of the frame on display, or nil when the live layer shows nothing.
    var surface: IOSurfaceRef? {
        guard let layer = surfaceLayer, !layer.isHidden, let contents = layer.contents else { return nil }
        let object = contents as CFTypeRef
        guard CFGetTypeID(object) == IOSurfaceGetTypeID() else { return nil }
        return (contents as! IOSurfaceRef)
    }

    /// The kept picture, or nil when none is shown.
    var picture: CGImage? {
        guard let layer = pictureLayer, !layer.isHidden, let contents = layer.contents else { return nil }
        let object = contents as CFTypeRef
        guard CFGetTypeID(object) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    /// A pixel of the frame on display, at a position between 0 and 1 from the top left.
    func livePixel(_ x: Double, _ y: Double) -> RGB? {
        guard let surface else { return nil }
        let column = min(IOSurfaceGetWidth(surface) - 1, Int(x * Double(IOSurfaceGetWidth(surface))))
        let row = min(IOSurfaceGetHeight(surface) - 1, Int(y * Double(IOSurfaceGetHeight(surface))))
        guard let pixel = SceneSurface.pixel(surface, x: column, y: row) else { return nil }
        return RGB(Int(pixel.red), Int(pixel.green), Int(pixel.blue))
    }

    var liveSize: (width: Int, height: Int)? {
        surface.map { (IOSurfaceGetWidth($0), IOSurfaceGetHeight($0)) }
    }

    /// A pixel of the kept picture, at a position between 0 and 1 from the top left.
    func picturePixel(_ x: Double, _ y: Double) -> RGB? {
        guard let picture else { return nil }
        return ImagePixels(picture)?.pixel(x, y)
    }
}

/// An image drawn into memory we can read: red, green, blue, unused, row 0 on top.
struct ImagePixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        bytes = buffer
    }

    func pixel(_ x: Double, _ y: Double) -> RGB {
        let column = min(width - 1, max(0, Int(x * Double(width)))), row = min(height - 1, max(0, Int(y * Double(height))))
        let offset = (row * width + column) * 4
        return RGB(Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }

    /// The mean over a small square, for pictures that went through scaling or colour matching.
    func mean(_ x: Double, _ y: Double, radius: Int = 3) -> RGB {
        let centreX = min(width - 1, max(0, Int(x * Double(width)))), centreY = min(height - 1, max(0, Int(y * Double(height))))
        var red = 0, green = 0, blue = 0, count = 0
        for row in max(0, centreY - radius)...min(height - 1, centreY + radius) {
            for column in max(0, centreX - radius)...min(width - 1, centreX + radius) {
                let offset = (row * width + column) * 4
                red += Int(bytes[offset]); green += Int(bytes[offset + 1]); blue += Int(bytes[offset + 2])
                count += 1
            }
        }
        return RGB(red / count, green / count, blue / count)
    }
}

/// A scene item for the test host: any folder with a `project.json` of type scene will do, since
/// the test host draws its own pattern. It declares the two properties the test host has.
struct TestSceneItem {
    let scratch: Scratch
    let item: ResolvedItem

    init() throws {
        scratch = try Scratch()
        try scratch.write("item/project.json", """
        {"type":"scene","file":"scene.json","title":"Test pattern","general":{"properties":{
          "topleft":{"order":1,"text":"Top left","type":"color","value":"1 0 0"},
          "bottomright":{"order":2,"text":"Bottom right (read at load)","type":"color","value":"1 1 1"}}}}
        """)
        try scratch.write("item/scene.json", "{}")
        try FileManager.default.createDirectory(at: scratch.url.appendingPathComponent("assets"), withIntermediateDirectories: true)
        item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
    }

    /// `faults` are the test host's `--fault` switches.
    func setup(faults: [String] = [], idleSeconds: TimeInterval = 60, executable: URL = TestBinaries.testHost) -> SceneSetup {
        SceneSetup(engine: "test", hostExecutable: executable, hostArguments: faults.flatMap { ["--fault", $0] },
                   assets: scratch.url.appendingPathComponent("assets", isDirectory: true),
                   cacheDirectory: scratch.url.appendingPathComponent("cache/scenehost/test", isDirectory: true),
                   storageDirectory: scratch.url.appendingPathComponent("storage/scene/item", isDirectory: true),
                   itemKey: "item", idleSeconds: idleSeconds)
    }

    @MainActor
    func configuration(faults: [String] = [], idleSeconds: TimeInterval = 60, width: Double = 320, height: Double = 200,
                       frameRate: Int = 60, properties: PropertySet? = nil) -> SceneRenderer.Configuration {
        var configuration = SceneRenderer.Configuration(
            item: item.folder ?? scratch.url, setup: setup(faults: faults, idleSeconds: idleSeconds),
            target: RenderTarget(pointWidth: width, pointHeight: height, scale: 1, frameRate: frameRate))
        configuration.properties = (properties ?? PropertySet(item: item)).payload()
        configuration.hostStandardError = URL(fileURLWithPath: "/dev/null")
        return configuration
    }
}

/// Collects log lines of a renderer.
final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
}
