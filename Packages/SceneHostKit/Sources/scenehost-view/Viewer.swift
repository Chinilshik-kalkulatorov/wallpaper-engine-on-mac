// scenehost-view: development viewer for scene hosts.
//
// Headless (default): starts a host, loads an item, waits for frame N, reads it back from the
// IOSurface, writes a PNG, prints the load result and the statistics.
// Window (--window): shows the frames in a small ordinary window that never activates and is
// ordered behind the other windows.
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SceneHostKit

let viewerUsage = """
    usage: scenehost-view --host <executable> --item <folder> [--assets <folder>] [--size WxH] [--fps N]
                          [--frames N] [--png <file>] [--property name=value]... [options]

      --host <executable>     the scene host to start
      --item <folder>         folder with project.json
      --assets <folder>       the Wallpaper Engine assets folder (omit when there is none)
      --size WxH              output size in pixels (default 1280x720)
      --fps N                 frames per second (default 30)
      --frames N              headless: the frame to capture (default 30)
      --png <file>            headless: where to write that frame
      --property name=value   user property override; value is JSON if it parses as JSON, else text
      --cache <dir>           cache directory for the host (default: a temporary one, removed at exit)
      --storage <dir>         script storage directory for the host (default: none)
      --unmuted               let the scene play its sound
      --transport <kind>      mach-rendezvous (default) or global-id
      --host-arg <argument>   extra argument for the host (repeatable)
      --timeout <seconds>     give up after this long (default 60)
      --measure <seconds>     after the capture, measure host and client cost for this long
      --measure-paused <s>    then pause and measure again for this long
      --window                show the frames in a window instead of capturing one
      --seconds <s>           window: how long to stay open (default 10)
      --time <seconds>        where the scene clock starts (load.time, default 0)
      --audio <source>        make a temporary audio ring, write this synthetic source into it at real
                              speed and send the host an audio request for it before the load:
                              tone:<Hz>[+<Hz>...][@<dBFS>], sweep[@<dBFS>], file:<WAV>, off (no ring)
      --option name=value     one of Wallpaper Engine's per-wallpaper options in the load: color, parallax
                              (true or false), brightness, contrast, saturation, hue, filterStrength
                              (0 to 100), filter (the name of a colour table)

    exit status: 0 ok, 2 load failed, 3 timed out, 4 the host ended, 64 bad arguments
    """

struct ViewerOptions {
    var host: URL?
    var item: String?
    var assets: String?
    var width = 1280
    var height = 720
    var fps = 30.0
    var frames: Int64 = 30
    var png: URL?
    var properties: [String: JSONValue] = [:]
    var cache: String?
    var storage: String?
    var muted = true
    var transport = SurfaceTransportKind.machRendezvous
    var hostArguments: [String] = []
    var timeout = 60.0
    var measure: Double?
    var measurePaused: Double?
    var window = false
    var seconds = 10.0
    var startTime = 0.0
    var audio: AudioTestSignal?
    var engineOptions = SceneOptions()
}

func viewerFail(_ text: String, status: Int32 = 64) -> Never {
    FileHandle.standardError.write(Data(("scenehost-view: " + text + "\n").utf8))
    if status == 64 { FileHandle.standardError.write(Data((viewerUsage + "\n").utf8)) }
    exit(status)
}

func absolutePath(_ path: String) -> String {
    URL(fileURLWithPath: path).standardizedFileURL.path
}

func parseViewerOptions(_ arguments: [String]) -> ViewerOptions {
    var options = ViewerOptions()
    var index = 0
    func value() -> String {
        index += 1
        guard index < arguments.count else { viewerFail("\(arguments[index - 1]) needs a value") }
        return arguments[index]
    }
    func number(_ text: String, _ option: String) -> Double {
        guard let number = Double(text), number.isFinite, number > 0 else { viewerFail("\(option): cannot use \"\(text)\"") }
        return number
    }
    while index < arguments.count {
        let option = arguments[index]
        switch option {
        case "--host": options.host = URL(fileURLWithPath: absolutePath(value()))
        case "--item": options.item = absolutePath(value())
        case "--assets": options.assets = absolutePath(value())
        case "--size":
            let text = value()
            let parts = text.lowercased().split(separator: "x")
            guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]), width > 0, height > 0 else {
                viewerFail("--size: cannot use \"\(text)\"")
            }
            options.width = width
            options.height = height
        case "--fps": options.fps = number(value(), option)
        case "--frames": options.frames = Int64(number(value(), option))
        case "--png": options.png = URL(fileURLWithPath: absolutePath(value()))
        case "--property":
            let text = value()
            guard let equals = text.firstIndex(of: "="), equals != text.startIndex else {
                viewerFail("--property needs name=value, got \"\(text)\"")
            }
            let raw = String(text[text.index(after: equals)...])
            options.properties[String(text[..<equals])] = JSONValue.parse(raw) ?? .string(raw)
        case "--cache": options.cache = absolutePath(value())
        case "--storage": options.storage = absolutePath(value())
        case "--unmuted": options.muted = false
        case "--transport":
            let text = value()
            guard let kind = SurfaceTransportKind(rawValue: text) else { viewerFail("--transport: cannot use \"\(text)\"") }
            options.transport = kind
        case "--host-arg": options.hostArguments.append(value())
        case "--timeout": options.timeout = number(value(), option)
        case "--measure": options.measure = number(value(), option)
        case "--measure-paused": options.measurePaused = number(value(), option)
        case "--window": options.window = true
        case "--seconds": options.seconds = number(value(), option)
        case "--time":
            let text = value()
            guard let seconds = Double(text), seconds.isFinite, seconds >= 0 else { viewerFail("--time: cannot use \"\(text)\"") }
            options.startTime = seconds
        case "--audio":
            let text = value()
            do {
                let signal = try AudioTestSignal.parse(text)
                options.audio = signal == .off ? nil : signal
            } catch {
                viewerFail("--audio: \(error)")
            }
        case "--option":
            let text = value()
            let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { viewerFail("--option needs name=value, got \"\(text)\"") }
            func flag() -> Bool {
                guard let flag = Bool(parts[1]) else { viewerFail("--option \(parts[0]) needs true or false") }
                return flag
            }
            func slider() -> Double {
                guard let value = Double(parts[1]), value >= 0, value <= 100 else { viewerFail("--option \(parts[0]) needs 0 to 100") }
                return value
            }
            switch parts[0] {
            case "color": options.engineOptions.color = flag()
            case "parallax": options.engineOptions.parallax = flag()
            case "brightness": options.engineOptions.brightness = slider()
            case "contrast": options.engineOptions.contrast = slider()
            case "saturation": options.engineOptions.saturation = slider()
            case "hue": options.engineOptions.hue = slider()
            case "filterStrength": options.engineOptions.filterStrength = slider()
            case "filter":
                guard EngineOptionDefaults.isValidFilterName(parts[1]) else { viewerFail("--option filter: not the name of a colour table") }
                options.engineOptions.filter = parts[1]
            default: viewerFail("--option: unknown option \(parts[0])")
            }
        case "--help", "-h":
            print(viewerUsage)
            exit(0)
        default:
            viewerFail("unknown argument \(option)")
        }
        index += 1
    }
    if options.host == nil { viewerFail("--host is required") }
    if options.item == nil { viewerFail("--item is required") }
    return options
}

/// Writes tightly packed BGRA rows (top row first) as an opaque sRGB PNG.
func writePNG(bgra: Data, width: Int, height: Int, to url: URL) -> Bool {
    guard let provider = CGDataProvider(data: bgra as CFData),
          let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
    let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
    guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                              bytesPerRow: width * 4, space: space, bitmapInfo: info, provider: provider,
                              decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

func megabytes(_ bytes: UInt64) -> String {
    String(format: "%.1f MB", Double(bytes) / 1_048_576)
}

func printLoadResult(_ loaded: LoadedEvent) {
    print("load: \(loaded.ok ? "ok" : "FAILED")\(loaded.error.map { " (\($0))" } ?? "")")
    if let width = loaded.sceneWidth, let height = loaded.sceneHeight { print("  scene: \(width)x\(height)") }
    if let built = loaded.layersBuilt, let wanted = loaded.drawableObjects {
        print("  layers built: \(built) of \(wanted) drawable objects")
    }
    print("  issues: \(loaded.issues.count)")
    for issue in loaded.issues {
        print("    [\(issue.kind)]\(issue.object.map { " object \($0):" } ?? "") \(issue.message)")
    }
    print("  unresolved resources: \(loaded.unresolved.count)")
    for path in loaded.unresolved { print("    \(path)") }
    print("  properties: \(loaded.properties.count)")
    for property in loaded.properties {
        print("    \(property.name) (\(property.type)) = \(property.value.serialized)")
    }
    print("  diagnostics: \(loaded.diagnostics.count)")
    for line in loaded.diagnostics { print("    \(line)") }
}

/// Collects what the handlers see. Used from the delivery queue and from the main flow.
final class ViewerState: @unchecked Sendable {
    private let lock = NSLock()
    private var gpuTotal = 0.0
    private var renderTotal = 0.0
    private var gpuMax = 0.0
    private var frameCount: Int64 = 0
    private var lastFrame: Int64 = 0
    private var hostStats: StatsEvent?
    private var captureTarget: Int64?
    private var captured: (data: Data, width: Int, height: Int, number: Int64, time: Double)?
    private var captureWaiter: CheckedContinuation<Bool, Never>?

    func note(_ frame: SceneFrame) {
        lock.lock()
        gpuTotal += frame.gpuMilliseconds
        renderTotal += frame.renderMilliseconds
        gpuMax = max(gpuMax, frame.gpuMilliseconds)
        frameCount += 1
        lastFrame = frame.number
        var waiter: CheckedContinuation<Bool, Never>?
        if let target = captureTarget, captured == nil, frame.number >= target,
           let data = SceneSurface.copyBGRA(frame.surface) {
            captured = (data, frame.width, frame.height, frame.number, frame.sceneTime)
            waiter = captureWaiter
            captureWaiter = nil
        }
        lock.unlock()
        waiter?.resume(returning: true)
    }

    func note(_ stats: StatsEvent) {
        lock.withLock { hostStats = stats }
    }

    var stats: StatsEvent? { lock.withLock { hostStats } }
    var capture: (data: Data, width: Int, height: Int, number: Int64, time: Double)? { lock.withLock { captured } }

    /// Resets the frame averages and returns the ones collected so far.
    func takeAverages() -> (frames: Int64, gpu: Double, render: Double, gpuMax: Double) {
        lock.lock(); defer { lock.unlock() }
        let result = (frameCount, frameCount > 0 ? gpuTotal / Double(frameCount) : 0,
                      frameCount > 0 ? renderTotal / Double(frameCount) : 0, gpuMax)
        gpuTotal = 0; renderTotal = 0; gpuMax = 0; frameCount = 0
        return result
    }

    /// Waits until a frame with at least this number was captured. False when the host ended or
    /// the wait was abandoned.
    func waitForCapture(of target: Int64) async -> Bool {
        await withCheckedContinuation { continuation in
            lock.lock()
            captureTarget = target
            captureWaiter = continuation
            lock.unlock()
        }
    }

    func abandonCapture() {
        lock.lock()
        let waiter = captureWaiter
        captureWaiter = nil
        lock.unlock()
        waiter?.resume(returning: false)
    }
}

func measure(label: String, seconds: Double, client: SceneHostClient, state: ViewerState) async {
    guard let pid = client.hostPID, let hostBefore = ProcessMetrics.usage(pid: pid),
          let selfBefore = ProcessMetrics.usage(pid: getpid()) else {
        print("measure (\(label)): the host is not running")
        return
    }
    let before = client.statistics
    _ = state.takeAverages()
    let start = ProcessMetrics.monotonicSeconds()
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    let elapsed = ProcessMetrics.monotonicSeconds() - start
    guard let hostAfter = ProcessMetrics.usage(pid: pid), let selfAfter = ProcessMetrics.usage(pid: getpid()) else {
        print("measure (\(label)): the host ended during the measurement")
        return
    }
    let after = client.statistics
    let averages = state.takeAverages()
    print(String(format: "measure (%@), %.1f s:", label, elapsed))
    print(String(format: "  host CPU: %.2f %% of one core (%.3f s CPU)", (hostAfter.cpuSeconds - hostBefore.cpuSeconds) / elapsed * 100,
                 hostAfter.cpuSeconds - hostBefore.cpuSeconds))
    print("  host physical footprint: \(megabytes(hostAfter.physicalFootprint))")
    print(String(format: "  host wake-ups: %.1f per second", Double(hostAfter.idleWakeups - hostBefore.idleWakeups) / elapsed))
    print(String(format: "  frames: %lld received, %lld delivered (%.2f per second), %lld dropped late, %lld dropped stale",
                 after.framesReceived - before.framesReceived, after.framesDelivered - before.framesDelivered,
                 Double(after.framesDelivered - before.framesDelivered) / elapsed,
                 after.framesDroppedLate - before.framesDroppedLate, after.framesDroppedStale - before.framesDroppedStale))
    print(String(format: "  frame time: GPU %.3f ms mean, %.3f ms max; start to GPU end %.3f ms mean", averages.gpu, averages.gpuMax, averages.render))
    print(String(format: "  client CPU: %.2f %% of one core (%.3f s CPU); client footprint %@",
                 (selfAfter.cpuSeconds - selfBefore.cpuSeconds) / elapsed * 100, selfAfter.cpuSeconds - selfBefore.cpuSeconds,
                 megabytes(selfAfter.physicalFootprint)))
    if let stats = state.stats {
        print(String(format: "  host says: %.2f fps, %lld frames, %lld skipped, paused %@, footprint %@", stats.fps, stats.frames,
                     stats.skipped, stats.paused ? "yes" : "no", megabytes(stats.footprint)))
    }
}

/// A window that shows frames and never becomes key or main.
final class PassiveWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class WindowPresenter {
    let layer = SceneSurfaceLayer()
    var window: PassiveWindow?

    func open(width: Int, height: Int, title: String) {
        let aspect = Double(width) / Double(height)
        let contentWidth = 480.0
        let rect = NSRect(x: 60, y: 60, width: contentWidth, height: (contentWidth / aspect).rounded())
        let window = PassiveWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        let view = NSView(frame: NSRect(origin: .zero, size: rect.size))
        view.wantsLayer = true
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.contentsScale = window.backingScaleFactor
        view.layer?.addSublayer(layer)
        window.contentView = view
        // Behind everything else, without activating the application or taking the keyboard.
        window.orderBack(nil)
        self.window = window
        // The window number lets a single-window capture tool find this window.
        print("window: number \(window.windowNumber), \(Int(rect.width))x\(Int(rect.height)) points, scale \(window.backingScaleFactor)")
    }
}

func runViewer(_ options: ViewerOptions) async -> Int32 {
    guard let host = options.host, let item = options.item else { return 64 }
    var temporaryCache: URL?
    var cache = options.cache
    if cache == nil {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dg-view-\(getpid())-\(UInt32.random(in: 0...UInt32.max))")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryCache = directory
        cache = directory.path
    }
    defer { if let temporaryCache { try? FileManager.default.removeItem(at: temporaryCache) } }

    var configuration = SceneHostClient.Configuration(executable: host)
    configuration.transport = options.transport
    configuration.arguments = options.hostArguments
    configuration.loadTimeout = max(configuration.loadTimeout, options.timeout)
    let state = ViewerState()
    let presenter: WindowPresenter? = options.window ? await MainActor.run { WindowPresenter() } : nil
    let delivery = options.window ? DispatchQueue.main : DispatchQueue(label: "scenehost-view.frames")
    let client = SceneHostClient(configuration: configuration, deliveryQueue: delivery)
    if let presenter {
        client.onFrame = { frame in
            state.note(frame)
            MainActor.assumeIsolated { presenter.layer.show(frame) }
        }
    } else {
        client.onFrame = { frame in state.note(frame) }
    }
    client.onStats = { stats in state.note(stats) }
    client.onLog = { level, text in print("host log [\(level.rawValue)]: \(text)") }
    client.onError = { text in print("host error: \(text)") }
    client.onExit = { exit in
        print("host: \(exit)")
        state.abandonCapture()
    }

    let hello: HelloEvent
    do {
        hello = try await client.start()
    } catch {
        print("start failed: \(error)")
        return 4
    }
    print("host: \(hello.engine) \(hello.engineVersion), protocol \(hello.protocolVersion), pid \(hello.pid), transport \(hello.transport.rawValue), limit \(hello.maximumWidth)x\(hello.maximumHeight), takes \(hello.takes.map { $0.isEmpty ? "nothing" : $0.joined(separator: " ") } ?? "(no list)")")

    // A synthetic sound in a ring of our own, at real speed, before the load (so that the first
    // frames already hear it).
    var pump: AudioRingPump?
    var ringDirectory: URL?
    defer {
        pump?.stop()
        if let ringDirectory { try? FileManager.default.removeItem(at: ringDirectory) }
    }
    if let signal = options.audio {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dg-view-ring-\(getpid())-\(UInt32.random(in: 0...UInt32.max))")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            ringDirectory = directory
            let path = directory.appendingPathComponent("pcm.ring").path
            let file = try AudioRingFile.create(at: path)
            let started = AudioRingPump(file: file, source: try AudioTestSource(signal: signal, sampleRate: 48000))
            started.start()
            pump = started
            try await client.setAudio(ring: path, enabled: true)
            print("audio: \(signal) into \(path)")
        } catch {
            print("audio: FAILED (\(error))")
            await client.terminate()
            return 4
        }
    }

    let parameters = LoadParameters(item: item, assets: options.assets, width: options.width, height: options.height,
                                    fps: options.fps, properties: options.properties, cacheDirectory: cache,
                                    storageDirectory: options.storage, muted: options.muted, startTime: options.startTime,
                                    options: options.engineOptions)
    let loadStart = ProcessMetrics.monotonicSeconds()
    do {
        let loaded = try await client.load(parameters)
        printLoadResult(loaded)
        print(String(format: "load time: %.0f ms", (ProcessMetrics.monotonicSeconds() - loadStart) * 1000))
    } catch SceneHostClientError.loadFailed(let loaded) {
        printLoadResult(loaded)
        await client.terminate()
        return 2
    } catch {
        print("load: FAILED (\(error))")
        let exit = await client.terminate()
        if case .requested = exit { return 2 }
        return 4
    }

    var status: Int32 = 0
    if let presenter {
        await MainActor.run { presenter.open(width: options.width, height: options.height, title: "scenehost-view") }
        if options.measure == nil {
            try? await Task.sleep(nanoseconds: UInt64(options.seconds * 1e9))
        }
    } else {
        // Headless: wait for frame N, with a time limit.
        let timeout = Task {
            try? await Task.sleep(nanoseconds: UInt64(options.timeout * 1e9))
            state.abandonCapture()
        }
        let captured = await state.waitForCapture(of: options.frames)
        timeout.cancel()
        if captured, let capture = state.capture {
            print(String(format: "captured frame %lld at scene time %.3f s, %lldx%lld", capture.number, capture.time, capture.width, capture.height))
            if let png = options.png {
                if writePNG(bgra: capture.data, width: capture.width, height: capture.height, to: png) {
                    print("wrote \(png.path)")
                } else {
                    print("could not write \(png.path)")
                    status = 1
                }
            }
        } else if client.hostPID == nil {
            status = 4
        } else {
            print("timed out waiting for frame \(options.frames)")
            status = 3
        }
    }

    if status == 0, let seconds = options.measure {
        await measure(label: options.window ? "running, window" : "running, headless", seconds: seconds, client: client, state: state)
    }
    if status == 0, let seconds = options.measurePaused {
        do {
            try await client.pause()
            // Let the frame in flight and the first paused statistics pass.
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            await measure(label: "paused", seconds: seconds, client: client, state: state)
            try await client.resume()
        } catch {
            print("pause failed: \(error)")
            status = 4
        }
    }

    let counters = client.statistics
    print("statistics: \(counters.framesReceived) frames received, \(counters.framesDelivered) delivered, \(counters.framesDroppedLate) dropped late, \(counters.framesDroppedStale) dropped stale")
    if let stats = counters.host {
        print(String(format: "host statistics: footprint %@, %.2f fps, %lld frames, %lld skipped", megabytes(stats.footprint), stats.fps, stats.frames, stats.skipped))
        if stats.readsAudio != nil || stats.audioFrames != nil || stats.audioPeak != nil {
            print("host audio: readsAudio \(stats.readsAudio.map { String($0) } ?? "-"), audioFrames \(stats.audioFrames.map { String($0) } ?? "-"), audioPeak \(stats.audioPeak.map { String(format: "%.4f", $0) } ?? "-")")
        }
    }
    let exit = await client.terminate()
    print("host ended: \(exit)")
    if status == 0, exit != .requested { status = 4 }
    return status
}

@main
enum ViewerMain {
    @MainActor
    static func main() {
        let options = parseViewerOptions(Array(CommandLine.arguments.dropFirst()))
        setvbuf(stdout, nil, _IOLBF, 0)
        if options.window {
            let application = NSApplication.shared
            // No Dock icon, no menu bar, and the application is never activated.
            application.setActivationPolicy(.accessory)
            Task {
                let status = await runViewer(options)
                exit(status)
            }
            application.run()
        } else {
            Task {
                let status = await runViewer(options)
                exit(status)
            }
            dispatchMain()
        }
    }
}
