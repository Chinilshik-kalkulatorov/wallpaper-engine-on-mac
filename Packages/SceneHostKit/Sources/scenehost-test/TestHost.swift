// scenehost-test: a scene host without any engine. It implements protocol v1 through the same
// runtime a real host uses and draws a generated moving pattern on the CPU, so that the client,
// the transport and the viewer can be tested without mirage. Switches make it misbehave on purpose.
import Foundation
import IOSurface
import SceneHostAudio
import SceneHostProtocol
import SceneHostRuntime

/// The picture, for a surface of W x H pixels (y counts from the top row):
///   top-left quarter      red     (255, 0, 0)    or the colour of property "topleft" ("r g b", 0...1)
///   top-right quarter     green   (0, 255, 0)
///   bottom-left quarter   blue    (0, 0, 255)
///   bottom-right quarter  white   (255, 255, 255) or the colour of property "bottomright", which
///                         this host reads only while it loads (it stands for a property an engine
///                         cannot change in a running scene)
///   while the sound is on (`load` with "muted": false, or `setMuted` false): a yellow square
///   (255, 255, 0) of 16x16 pixels centred in the picture; the host itself plays nothing
///   a black bar 8 pixels wide over the full height, left edge at x = (frame * 4) mod (W - 8)
///   after a `pointer` request: a 16x16 square centred on the pointer, magenta (255, 0, 255) while
///   button 1 is down, cyan (0, 255, 255) otherwise
///   after a click (button 1 went down and came up again): an orange square (255, 128, 0) of
///   96x96 pixels centred where the button went down, below the pointer square; it stays until
///   the next load, and so do the marks of up to 31 clicks before it
/// The four quarters differ, so a flipped or mirrored picture and swapped colour channels all show.
///
/// The optional parts of protocol v1 (`--takes`, by default all of them), so that a client can be
/// tested against a host that takes everything and against one that takes nothing:
///   setVolume   the yellow square is (255 v, 255 v, 0) for a volume v
///   setRate     the scene clock of the frames runs at the rate (the runtime does that)
///   scaling     the pattern stands for a scene of the size `--scene-size` (default: the output
///               size, so that every mode gives the same picture): it is drawn into the rectangle
///               that `fill`, `fit`, `stretch` or `center` gives it, and what it does not cover
///               has the `background` colour
///   flip        the picture is mirrored left to right, the bar and the pointer square included
///   scale       the bar is 8 / scale pixels wide (it stands for a picture drawn with fewer
///               pixels and scaled up)
///   fps         a new frame rate without a load (the runtime does that)
///   buttons     the mouse buttons of `pointer` (without it the runtime hands the engine none:
///               the pointer square stays cyan and no click leaves a mark)
///   audio       (increment 6) the `audio` request: while a ring is given and enabled, a bar in the
///               bottom-left corner of the surface (not mirrored, drawn over everything): 32 pixels
///               wide, a black track a quarter of the height high, and from its bottom up a pink
///               (255, 0, 128) bar of round(level x track height) pixels, where level is the largest
///               absolute sample of the ring's newest 1/30 s (0 when no new frame came for 250 ms).
///               `stats` say `audioFrames` and `audioPeak` (that level), and `readsAudio`: true when
///               the host was started with `--reads-audio`, false otherwise
///   color, brightness, contrast, saturation, hue
///               (increment 6) while `color` is true, the colours of the four quarters (not the bar,
///               the squares or the marks) go through: x (b/50)^2, then (x - 0.5)(c/50)^0.5 + 0.5,
///               then luma + (x - luma)(s/50)^0.5 with Rec. 709 luma, then a hue turn of h/100 - 0.5
///               (HSV), each channel clamped to 0...1. All at 50 changes nothing
///   filter, filterStrength, parallax
///               (increment 6) taken and reported, not drawn: a `filter` must name a file
///               `<assets>/materials/lut/<name>.tex` of the load's assets folder (refused otherwise)
///   After every load and every `setOptions` that carries one of the names of increment 6 the
///   host writes a `log` line (level info) "options in force: color=<b> brightness=<n> contrast=<n>
///   saturation=<n> hue=<n> filter=<name> filterStrength=<n> parallax=<b>".
///
/// `--picture` replaces the pattern by a picture without anything in it, for a client that looks
/// at what a host draws (the agent's picture check): `flat` is one colour over the whole surface
/// in every frame (a scene that loads and draws nothing), `flat-for=<seconds>` is that for the
/// first seconds of the scene clock after a load and the pattern from then on (a scene that
/// fades in), `line=<thickness>` is a white line of that many pixels across the whole width on
/// black and `dot=<size>` a white square of that many pixels on black, both standing still at a
/// third of the height (and of the width): a scene whose only drawing is thin or small. The load
/// itself reports success in every case.
final class PatternEngine: SceneEngine {
    enum Fault: Equatable {
        case none
        case crashOnLoad
        case crashAfterFrames(Int)
        case exitAfterFrames(Int)
        case hangAfterFrames(Int)
        case garbageAfterFrames(Int)
        /// A `log` event with a field nested this many arrays deep, after three frames.
        case deepLine(depth: Int)
        case fatalAfterFrames(Int)
        case slowFrames(milliseconds: Int)
        case loadError
        case hangOnLoad
        case slowLoad(milliseconds: Int)
        /// Takes this much memory while it loads, 8 MB every 20 ms, and keeps it.
        case growOnLoad(megabytes: Int)
        /// From the tenth frame on takes 8 MB with every frame until it holds this much.
        case growWhileRunning(megabytes: Int)
        /// After this many frames of a load every further frame fails: the host stays alive,
        /// answers and writes its lines, and shows nothing new.
        case framesFailAfter(Int)
        /// From this load on (the first load is 1) every frame fails.
        case framesFailFromLoad(Int)
        /// After this many frames of a load the picture stops changing: every further tick is
        /// reported as unchanged and no frame is published (an engine that draws on demand).
        case stillAfterFrames(Int)
    }

    /// The optional parts this host takes (`--takes`).
    var takes: [String] = HostTake.all
    /// `--rate-range <min>-<max>`: the rates the host accepts, like an engine with limits.
    var rateRange: ClosedRange<Double>?
    /// `--scene-size <W>x<H>`: the size of the scene the pattern stands for. Nil: the output size.
    var sceneSize: (width: Int, height: Int)?
    /// `--issues <n>` and `--unresolved <n>`: what every successful load reports as missing, like
    /// an engine that loaded a scene with parts left out.
    var reportedIssues = 0
    var reportedUnresolved = 0
    /// `--picture`: what is drawn instead of the pattern.
    enum Picture: Equatable {
        case pattern
        /// One colour over the whole surface, in every frame.
        case flat(UInt8, UInt8, UInt8)
        /// Black for this many seconds of the scene clock after a load, the pattern afterwards.
        case flatFor(seconds: Double)
        /// A white line of this many pixels across the whole width, on black, standing still.
        case line(thickness: Int)
        /// A white square of this many pixels, on black, standing still.
        case dot(size: Int)
    }
    var picture = Picture.pattern
    /// The scene clock of the first frame of the load in force, for `flatFor`.
    private var firstFrameTime: Double?
    /// `--fail-items <text>`: a load of an item whose folder name contains this text fails, so a
    /// test can have one item of several fail inside the host (the loads of the others succeed).
    var failingItems: String?
    private var volume: Double = 1
    private var scaling = SceneScaling.fill
    private var background: (UInt8, UInt8, UInt8) = (0, 0, 0)
    private var flip = false
    private var scale: Double = 1
    /// Wallpaper Engine's per-wallpaper options in force (increment 6).
    private var engineOptions = EngineOptions()
    /// The assets folder of the load in force, where a `filter` must be.
    private var assets: String?

    /// `--reads-audio`: `stats.readsAudio` says true (a scene that reads the sound).
    var readsAudio = false
    /// Reads the ring of the `audio` request while a scene plays; the bar shows its newest level.
    private lazy var feeder = AudioRingFeeder(label: "dev.driftglass.scenehost-test.audio", measuresNewestPeak: true) { _, _ in }
    private var paused = false

    /// Loads that got as far as the engine, for `frames-fail-from-load`.
    private var loads = 0

    /// Memory taken on purpose (`grow-on-load`, `grow-while-running`): every page written, so
    /// that it counts in the physical footprint. Never more than the fault names.
    private var ballast: [UnsafeMutableRawPointer] = []
    private static let ballastStep = 8 * 1_048_576

    private func takeBallast() {
        guard let block = malloc(Self.ballastStep) else { return }
        // Not all the same byte in every page, so that the pages are really kept apart.
        memset(block, Int32(truncatingIfNeeded: ballast.count &+ 1), Self.ballastStep)
        ballast.append(block)
    }

    /// `--fault no-set-muted`: refuse `setMuted`, like an engine without live sound control.
    var refusesSetMuted = false

    let name = "test-pattern"
    let version = "1"
    let maximumWidth = 2560
    let maximumHeight = 1664

    var fault = Fault.none
    var emitRawLine: (String) -> Void = { _ in }
    /// `--log-ports-every <n>`: a log event with the Mach port names of this process every n frames.
    var logPortsEvery = 0
    var log: (String) -> Void = { _ in }
    var reportFatal: (String) -> Never = { _ in _exit(1) }

    private var surfaces: [SurfaceHandle] = []
    private var framesDrawn = 0
    private var topLeft: (UInt8, UInt8, UInt8) = (255, 0, 0)
    private var bottomRight: (UInt8, UInt8, UInt8) = (255, 255, 255)
    /// True only inside `load`: "bottomright" is read then and at no other time.
    private var loading = false
    private var soundOn = false
    private var pointer: (x: Double, y: Double, buttons: Int)?
    /// Where button 1 went down, until it comes up again.
    private var pressedAt: (x: Double, y: Double)?
    /// Where the clicks of this load began, oldest first.
    private var clicks: [(x: Double, y: Double)] = []
    private static let clickMarkLimit = 32
    private static let clickMarkSize = 96

    func load(_ parameters: LoadParameters, surfaces: [SurfaceHandle]) -> EngineLoadResult {
        switch fault {
        case .crashOnLoad: PatternEngine.die()
        case .loadError: return .failure("the test host was told to fail the load")
        case .hangOnLoad: while true { sleep(1000) }
        case .slowLoad(let milliseconds): usleep(useconds_t(milliseconds * 1000))
        case .growOnLoad(let megabytes):
            while ballast.count * 8 < megabytes {
                takeBallast()
                usleep(20_000)
            }
        default: break
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parameters.item, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure("item folder not found: \(parameters.item)")
        }
        let folderName = URL(fileURLWithPath: parameters.item).lastPathComponent
        if let failingItems, folderName.contains(failingItems) {
            return .failure("the test host was told to fail the load of items named like \(failingItems) (\(folderName))")
        }
        self.surfaces = surfaces
        loads += 1
        framesDrawn = 0
        firstFrameTime = nil
        pointer = nil
        pressedAt = nil
        clicks = []
        topLeft = (255, 0, 0)
        bottomRight = (255, 255, 255)
        soundOn = !parameters.muted
        // What the load says about the optional parts, as far as this host takes them.
        volume = takes.contains(HostTake.setVolume) ? (parameters.options.volume ?? 1) : 1
        scaling = .fill
        background = (0, 0, 0)
        flip = false
        scale = 1
        engineOptions = EngineOptions()
        assets = parameters.assets
        var loadOptions = parameters.options
        loadOptions.volume = nil
        loadOptions.rate = nil
        loadOptions.fps = nil
        if let problem = filterProblem(loadOptions) { return .failure(problem) }
        apply(loadOptions)
        if loadOptions.hasEngineOptions, takes.contains(where: HostTake.engineOptions.contains) { log(optionsLine) }
        paused = false
        feeder.setActive(true)
        var result = EngineLoadResult(ok: true)
        loading = true
        defer { loading = false }
        do {
            try setProperties(parameters.properties)
        } catch {
            return .failure("\(error)")
        }
        result.properties = [DeclaredProperty(name: "topleft", type: "color", label: "Top-left colour",
                                              value: .string(colourText(topLeft))),
                             DeclaredProperty(name: "bottomright", type: "color", label: "Bottom-right colour (read at load)",
                                              value: .string(colourText(bottomRight)))]
        result.sceneWidth = sceneSize?.width ?? parameters.width
        result.sceneHeight = sceneSize?.height ?? parameters.height
        result.drawableObjects = 1
        result.layersBuilt = 1
        result.diagnostics = ["generated pattern, no engine"]
        result.issues = (0..<reportedIssues).map { LoadIssue(kind: "other", object: $0 + 1, message: "the test host was told to report issue \($0 + 1)") }
        result.unresolved = (0..<reportedUnresolved).map { "materials/missing-\($0 + 1).tex" }
        return result
    }

    private func colourText(_ colour: (UInt8, UInt8, UInt8)) -> String {
        func part(_ value: UInt8) -> String { JSONValue.number(Double(value) / 255).serialized }
        return "\(part(colour.0)) \(part(colour.1)) \(part(colour.2))"
    }

    func setProperties(_ properties: [String: JSONValue]) throws {
        var colours: [String: (UInt8, UInt8, UInt8)] = [:]
        for (name, value) in properties {
            guard name == "topleft" || name == "bottomright" else { throw EngineFailure("unknown property \"\(name)\"") }
            let parts = (value.stringValue ?? "").split(separator: " ").compactMap { Double($0) }
            guard parts.count == 3, parts.allSatisfy({ $0 >= 0 && $0 <= 1 }) else {
                throw EngineFailure("property \"\(name)\" needs three numbers between 0 and 1")
            }
            colours[name] = (UInt8((parts[0] * 255).rounded()), UInt8((parts[1] * 255).rounded()), UInt8((parts[2] * 255).rounded()))
        }
        if let colour = colours["topleft"] { topLeft = colour }
        // Taken while loading only: the running picture keeps the colour it was loaded with.
        if loading, let colour = colours["bottomright"] { bottomRight = colour }
    }

    func propertiesNeedingReload(among names: [String]) -> [String] {
        names.filter { $0 == "bottomright" }
    }

    func setMuted(_ muted: Bool) throws {
        if refusesSetMuted { throw EngineFailure("the test host was told to refuse setMuted") }
        if !takes.contains(HostTake.setMuted) { throw EngineFailure("this host does not take setMuted") }
        soundOn = !muted
    }

    func setVolume(_ volume: Double) throws {
        self.volume = volume
    }

    func setOptions(_ options: SceneOptions) throws {
        if let problem = filterProblem(options) { throw EngineFailure(problem) }
        apply(options)
        if options.hasEngineOptions { log(optionsLine) }
    }

    /// Takes the values that are given and that this host takes; the others stay.
    private func apply(_ options: SceneOptions) {
        if takes.contains(HostTake.scaling) {
            if let value = options.scaling { scaling = value }
            if let text = options.background, let colour = SceneOptions.colour(text) {
                background = (UInt8((colour.red * 255).rounded()), UInt8((colour.green * 255).rounded()),
                              UInt8((colour.blue * 255).rounded()))
            }
        }
        if takes.contains(HostTake.flip), let value = options.flip { flip = value }
        if takes.contains(HostTake.scale), let value = options.scale { scale = value }
        // Each of Wallpaper Engine's options only when its own name is taken.
        var taken = SceneOptions()
        if takes.contains(HostTake.color) { taken.color = options.color }
        if takes.contains(HostTake.brightness) { taken.brightness = options.brightness }
        if takes.contains(HostTake.contrast) { taken.contrast = options.contrast }
        if takes.contains(HostTake.saturation) { taken.saturation = options.saturation }
        if takes.contains(HostTake.hue) { taken.hue = options.hue }
        if takes.contains(HostTake.filter) { taken.filter = options.filter }
        if takes.contains(HostTake.filterStrength) { taken.filterStrength = options.filterStrength }
        if takes.contains(HostTake.parallax) { taken.parallax = options.parallax }
        engineOptions.apply(taken)
    }

    /// Why a `filter` cannot be used, or nil: it must be a file of the load's assets folder.
    private func filterProblem(_ options: SceneOptions) -> String? {
        guard takes.contains(HostTake.filter), let name = options.filter, !name.isEmpty else { return nil }
        guard let assets else { return "the colour table \"\(name)\" cannot be used: the load named no assets folder" }
        let path = "\(assets)/materials/lut/\(name).tex"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return "the colour table \"\(name)\" is not in the assets folder (materials/lut/\(name).tex)"
        }
        return nil
    }

    private var optionsLine: String {
        func number(_ value: Double) -> String { JSONValue.number(value).serialized }
        let options = engineOptions
        return "options in force: color=\(options.color) brightness=\(number(options.brightness)) contrast=\(number(options.contrast)) saturation=\(number(options.saturation)) hue=\(number(options.hue)) filter=\(options.filter) filterStrength=\(number(options.filterStrength)) parallax=\(options.parallax)"
    }

    func setAudio(ring: String?, enabled: Bool) throws {
        do {
            try feeder.configure(ring: ring, enabled: enabled)
        } catch {
            throw EngineFailure(error.description)
        }
    }

    var audioStatistics: AudioStatistics? {
        guard takes.contains(HostTake.audio) else { return nil }
        let feed = feeder.statistics
        return AudioStatistics(readsAudio: readsAudio, frames: feed.frames, peak: feed.newestPeak)
    }

    /// The colour of a quarter after the colour options (see the comment of this class).
    private func adjusted(_ colour: (UInt8, UInt8, UInt8)) -> (UInt8, UInt8, UInt8) {
        let options = engineOptions
        guard options.color else { return colour }
        var rgb = [Double(colour.0) / 255, Double(colour.1) / 255, Double(colour.2) / 255]
        let brightness = pow(options.brightness / 50, 2)
        let contrast = pow(options.contrast / 50, 0.5)
        let saturation = pow(options.saturation / 50, 0.5)
        rgb = rgb.map { $0 * brightness }
        rgb = rgb.map { ($0 - 0.5) * contrast + 0.5 }
        let luma = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        rgb = rgb.map { luma + ($0 - luma) * saturation }
        rgb = rgb.map { min(1, max(0, $0)) }
        let turn = options.hue / 100 - 0.5
        if turn != 0 { rgb = Self.turnHue(rgb, by: turn) }
        func byte(_ value: Double) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        return (byte(rgb[0]), byte(rgb[1]), byte(rgb[2]))
    }

    /// Turns the hue of an RGB colour (0...1 each) by a share of a full turn, in HSV.
    static func turnHue(_ rgb: [Double], by turn: Double) -> [Double] {
        let high = rgb.max() ?? 0, low = rgb.min() ?? 0, span = high - low
        guard span > 0 else { return rgb }
        var hue: Double
        if high == rgb[0] { hue = (rgb[1] - rgb[2]) / span }
        else if high == rgb[1] { hue = 2 + (rgb[2] - rgb[0]) / span }
        else { hue = 4 + (rgb[0] - rgb[1]) / span }
        hue = (hue / 6 + turn).truncatingRemainder(dividingBy: 1)
        if hue < 0 { hue += 1 }
        let saturation = span / high, value = high
        let sector = hue * 6, index = Int(sector) % 6, fraction = sector - floor(sector)
        let p = value * (1 - saturation), q = value * (1 - saturation * fraction), t = value * (1 - saturation * (1 - fraction))
        switch index {
        case 0: return [value, t, p]
        case 1: return [q, value, p]
        case 2: return [p, value, t]
        case 3: return [p, q, value]
        case 4: return [t, p, value]
        default: return [value, p, q]
        }
    }

    func setPointer(x: Double, y: Double, buttons: Int) {
        let wasDown = (pointer?.buttons ?? 0) & 1 != 0, isDown = buttons & 1 != 0
        if isDown, !wasDown { pressedAt = (x, y) }
        if !isDown, wasDown, let press = pressedAt {
            // A click: the button came up again. The mark is where it went down.
            clicks.append(press)
            if clicks.count > Self.clickMarkLimit { clicks.removeFirst(clicks.count - Self.clickMarkLimit) }
            pressedAt = nil
        }
        pointer = (x, y, buttons)
    }

    func setPaused(_ paused: Bool) {
        self.paused = paused
        feeder.setActive(!paused && !surfaces.isEmpty)
    }

    /// Dies by a signal, like a crash. SIGKILL to itself rather than abort(), so that macOS does
    /// not write a crash report into the owner's Library every time the tests run.
    static func die() -> Never {
        kill(getpid(), SIGKILL)
        while true { sleep(1000) }
    }

    func unload() {
        surfaces = []
        feeder.setActive(false)
    }

    func render(surfaceIndex: Int, time: Double,
                completion: @escaping @Sendable (Result<FrameTimings, EngineFailure>) -> Void) {
        guard surfaces.indices.contains(surfaceIndex) else {
            return completion(.failure(EngineFailure("no surface \(surfaceIndex)")))
        }
        switch fault {
        case .crashAfterFrames(let count) where framesDrawn >= count: PatternEngine.die()
        case .exitAfterFrames(let count) where framesDrawn >= count: _exit(3)
        case .hangAfterFrames(let count) where framesDrawn >= count: while true { sleep(1000) }
        case .garbageAfterFrames(let count) where framesDrawn == count:
            emitRawLine("\u{1}\u{2} not json at all }}}")
        case .deepLine(let depth) where framesDrawn == 3:
            emitRawLine(#"{"type":"log","level":"info","text":"deep","extra":"#
                + String(repeating: "[", count: depth) + String(repeating: "]", count: depth) + "}")
        case .fatalAfterFrames(let count) where framesDrawn >= count:
            reportFatal("the test host was told to fail fatally after \(count) frames")
        case .slowFrames(let milliseconds): usleep(useconds_t(milliseconds * 1000))
        case .growWhileRunning(let megabytes) where framesDrawn >= 10 && ballast.count * 8 < megabytes: takeBallast()
        case .framesFailAfter(let count) where framesDrawn >= count:
            return completion(.failure(EngineFailure("the test host was told to fail every frame after \(count)")))
        case .framesFailFromLoad(let number) where loads >= number:
            return completion(.failure(EngineFailure("the test host was told to fail every frame from load \(number) on")))
        case .stillAfterFrames(let count) where framesDrawn >= count:
            return completion(.success(FrameTimings(gpuMilliseconds: 0, unchanged: true)))
        default: break
        }
        framesDrawn += 1
        if firstFrameTime == nil { firstFrameTime = time }
        switch picture {
        case .flat(let red, let green, let blue):
            drawFlat(into: surfaces[surfaceIndex].surface, red, green, blue)
        case .flatFor(let seconds) where time - (firstFrameTime ?? time) < seconds:
            drawFlat(into: surfaces[surfaceIndex].surface, 0, 0, 0)
        case .line(let thickness):
            drawSmall(into: surfaces[surfaceIndex].surface, wide: nil, high: thickness)
        case .dot(let size):
            drawSmall(into: surfaces[surfaceIndex].surface, wide: size, high: size)
        default:
            draw(into: surfaces[surfaceIndex].surface, frame: framesDrawn)
        }
        if feeder.delivers {
            drawAudioBar(into: surfaces[surfaceIndex].surface, level: feeder.statistics.newestPeak)
        }
        if logPortsEvery > 0, framesDrawn % logPortsEvery == 0 {
            log("ports frame=\(framesDrawn) total=\(PortCounts.current().total)")
        }
        completion(.success(FrameTimings(gpuMilliseconds: 0)))
    }

    /// One colour over the whole surface: what a scene that loads and draws nothing looks like.
    private func drawFlat(into surface: IOSurfaceRef, _ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        guard IOSurfaceLock(surface, [], nil) == KERN_SUCCESS else { return }
        defer { IOSurfaceUnlock(surface, [], nil) }
        var pattern = UInt32(blue) | UInt32(green) << 8 | UInt32(red) << 16 | 0xFF00_0000
        let width = IOSurfaceGetWidth(surface), stride = IOSurfaceGetBytesPerRow(surface)
        let base = IOSurfaceGetBaseAddress(surface)
        for row in 0..<IOSurfaceGetHeight(surface) {
            memset_pattern4(base.advanced(by: row * stride), &pattern, width * 4)
        }
    }

    /// The width of the sound bar, and its colour.
    static let audioBarWidth = 32
    static let audioBarColour: (UInt8, UInt8, UInt8) = (255, 0, 128)

    /// The rectangle of the sound bar's track (x, y from the top, width, height) and the height
    /// of the bar for a level, in a frame of `width` x `height`: bottom-left, a quarter high.
    static func audioBar(width: Int, height: Int, level: Double) -> (track: (x: Int, y: Int, width: Int, height: Int), bar: Int) {
        let trackHeight = max(1, height / 4)
        let bar = Int((min(1, max(0, level)) * Double(trackHeight)).rounded())
        return ((0, height - trackHeight, min(width, audioBarWidth), trackHeight), bar)
    }

    /// The sound bar: what a picture of a wallpaper shows of delivered sound.
    private func drawAudioBar(into surface: IOSurfaceRef, level: Double) {
        guard IOSurfaceLock(surface, [], nil) == KERN_SUCCESS else { return }
        defer { IOSurfaceUnlock(surface, [], nil) }
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface), stride = IOSurfaceGetBytesPerRow(surface)
        let base = IOSurfaceGetBaseAddress(surface)
        let place = Self.audioBar(width: width, height: height, level: level)
        var black: UInt32 = 0xFF00_0000
        let colour = Self.audioBarColour
        var pink = UInt32(colour.2) | UInt32(colour.1) << 8 | UInt32(colour.0) << 16 | 0xFF00_0000
        let bottom = place.track.y + place.track.height
        for row in place.track.y..<bottom {
            let start = base.advanced(by: row * stride + place.track.x * 4)
            if row >= bottom - place.bar {
                memset_pattern4(start, &pink, place.track.width * 4)
            } else {
                memset_pattern4(start, &black, place.track.width * 4)
            }
        }
    }

    /// Black with one white rectangle that begins at a third of the height and, for a dot, at a
    /// third of the width (`wide` nil: across the whole width). Where it lies is part of the
    /// test host's contract: `PatternEngine.smallThing` says it for a size.
    private func drawSmall(into surface: IOSurfaceRef, wide: Int?, high: Int) {
        drawFlat(into: surface, 0, 0, 0)
        guard IOSurfaceLock(surface, [], nil) == KERN_SUCCESS else { return }
        defer { IOSurfaceUnlock(surface, [], nil) }
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface), stride = IOSurfaceGetBytesPerRow(surface)
        let place = Self.smallThing(width: width, height: height, wide: wide, high: high)
        guard place.width > 0, place.height > 0 else { return }
        let base = IOSurfaceGetBaseAddress(surface)
        for row in place.y..<(place.y + place.height) {
            memset(base.advanced(by: row * stride + place.x * 4), 0xFF, place.width * 4)
        }
    }

    /// The rectangle of `--picture line=` and `dot=` in a frame of `width` x `height` pixels
    /// (`y` from the top row), cut to the frame.
    static func smallThing(width: Int, height: Int, wide: Int?, high: Int) -> (x: Int, y: Int, width: Int, height: Int) {
        let x = wide == nil ? 0 : width / 3, y = height / 3
        return (x, y, max(0, min(wide ?? width, width - x)), max(0, min(high, height - y)))
    }

    private func draw(into surface: IOSurfaceRef, frame: Int) {
        guard IOSurfaceLock(surface, [], nil) == KERN_SUCCESS else { return }
        defer { IOSurfaceUnlock(surface, [], nil) }
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        let stride = IOSurfaceGetBytesPerRow(surface)
        let base = IOSurfaceGetBaseAddress(surface)
        // One pixel in memory order blue, green, red, alpha, as a little-endian 32-bit value.
        func packed(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> UInt32 {
            UInt32(b) | UInt32(g) << 8 | UInt32(r) << 16 | 0xFF00_0000
        }
        func fill(row: Int, from x0: Int, to x1: Int, _ value: UInt32) {
            guard x1 > x0 else { return }
            var pattern = value
            memset_pattern4(base.advanced(by: row * stride + x0 * 4), &pattern, (x1 - x0) * 4)
        }
        // Where the pattern lands: the whole output, or the rectangle the scaling mode gives a
        // scene of `sceneSize`.
        let scene = sceneSize ?? (width, height)
        var rect = Self.contentRect(scaling: scaling, sceneWidth: scene.width, sceneHeight: scene.height,
                                    width: width, height: height)
        if flip { rect.x = width - rect.x - rect.width }
        let left = max(0, rect.x), right = min(width, rect.x + rect.width)
        let upper = max(0, rect.y), lower = min(height, rect.y + rect.height)
        let halfX = rect.x + rect.width / 2, halfY = rect.y + rect.height / 2
        let barWidth = max(1, Int((8 / max(0.05, scale)).rounded()))
        var barX = rect.x + (frame * 4) % max(1, rect.width - barWidth)
        if flip { barX = rect.x + rect.width - (barX - rect.x) - barWidth }
        // The colour options (increment 6) change the four quarters, nothing else.
        let quarters = (adjusted(topLeft), adjusted((0, 255, 0)), adjusted((0, 0, 255)), adjusted(bottomRight))
        let topLeftColour = packed(quarters.0.0, quarters.0.1, quarters.0.2), topRightColour = packed(quarters.1.0, quarters.1.1, quarters.1.2)
        let bottomLeftColour = packed(quarters.2.0, quarters.2.1, quarters.2.2)
        let bottomRightColour = packed(quarters.3.0, quarters.3.1, quarters.3.2)
        // Mirrored: what was on the left is on the right.
        let top = flip ? (topRightColour, topLeftColour) : (topLeftColour, topRightColour)
        let bottom = flip ? (bottomRightColour, bottomLeftColour) : (bottomLeftColour, bottomRightColour)
        let bars = packed(background.0, background.1, background.2)
        for row in 0..<height {
            guard row >= upper, row < lower else {
                fill(row: row, from: 0, to: width, bars)
                continue
            }
            let colours = row < halfY ? top : bottom
            fill(row: row, from: 0, to: left, bars)
            fill(row: row, from: left, to: min(right, max(left, halfX)), colours.0)
            fill(row: row, from: max(left, min(right, halfX)), to: right, colours.1)
            fill(row: row, from: right, to: width, bars)
            fill(row: row, from: max(left, barX), to: min(right, barX + barWidth), packed(0, 0, 0))
        }
        if soundOn {
            let level = UInt8((255 * min(1, max(0, volume))).rounded())
            for row in max(0, height / 2 - 8)..<min(height, height / 2 + 8) {
                fill(row: row, from: max(0, width / 2 - 8), to: min(width, width / 2 + 8), packed(level, level, 0))
            }
        }
        for click in clicks {
            let x = flip ? 1 - click.x : click.x
            let centreX = Int(x * Double(width - 1)), centreY = Int(click.y * Double(height - 1))
            let half = Self.clickMarkSize / 2
            for row in max(0, centreY - half)..<min(height, centreY + half) {
                fill(row: row, from: max(0, centreX - half), to: min(width, centreX + half), packed(255, 128, 0))
            }
        }
        if let pointer {
            let x = flip ? 1 - pointer.x : pointer.x
            let centreX = Int(x * Double(width - 1)), centreY = Int(pointer.y * Double(height - 1))
            let colour = pointer.buttons & 1 != 0 ? packed(255, 0, 255) : packed(0, 255, 255)
            for row in max(0, centreY - 8)..<min(height, centreY + 8) {
                fill(row: row, from: max(0, centreX - 8), to: min(width, centreX + 8), colour)
            }
        }
    }

    /// The rectangle (in output pixels, origin top left, possibly larger than the output) that a
    /// scene of this size gets in an output of `width` x `height`.
    static func contentRect(scaling: SceneScaling, sceneWidth: Int, sceneHeight: Int, width: Int,
                            height: Int) -> (x: Int, y: Int, width: Int, height: Int) {
        let sceneW = Double(max(1, sceneWidth)), sceneH = Double(max(1, sceneHeight))
        let outW = Double(width), outH = Double(height)
        var contentW = outW, contentH = outH
        switch scaling {
        case .stretch:
            break
        case .fill:
            let factor = max(outW / sceneW, outH / sceneH)
            contentW = sceneW * factor
            contentH = sceneH * factor
        case .fit:
            let factor = min(outW / sceneW, outH / sceneH)
            contentW = sceneW * factor
            contentH = sceneH * factor
        case .center:
            contentW = sceneW
            contentH = sceneH
        }
        let w = max(1, Int(contentW.rounded())), h = max(1, Int(contentH.rounded()))
        return ((width - w) / 2, (height - h) / 2, w, h)
    }
}

let usage = """
    usage: scenehost-test [options]
    \(HostOptions.usage)
      --log-ports-every <n>          a log event with this process's Mach port count every n frames
      --takes <list>                 the optional parts of the protocol this host takes: all (default),
                                     none, or names separated by commas (setMuted, setVolume, setRate,
                                     scaling, flip, scale, fps, buttons, audio, color, brightness,
                                     contrast, saturation, hue, filter, filterStrength, parallax)
      --scene-size <W>x<H>           the size of the scene the pattern stands for (default: the output size)
      --rate-range <min>-<max>       the rates setRate accepts (default: any)
      --footprint-budget <MB>        accepted and ignored (an option of the wm host, which this host
                                     can stand in for; it has no memory budget of its own)
      --issues <n>                   every successful load reports n issues (a load with parts missing)
      --unresolved <n>               every successful load reports n files that were not found
      --fail-items <text>            a load of an item whose folder name contains <text> fails
      --reads-audio                  stats say readsAudio true (a scene that reads the sound)
      --audio-ring-helper <path>     no host: stand in for the agent's audio helper on this ring (for
                                     tests of the control fields across two processes): say idle and
                                     granted, write a 440 Hz tone at -12 dBFS at real speed while the
                                     agent wants capture (state capturing), say not running and exit
                                     when it no longer does; give up after 30 s (state failed)
      --picture <what>               what is drawn instead of the pattern (the load still succeeds):
          flat                       one colour (black) over the whole surface in every frame
          flat=<r>,<g>,<b>           the same in this colour (0 to 255 each)
          flat-for=<seconds>         black for the first seconds of the scene clock after a load,
                                     the pattern from then on (a scene that fades in)
          line=<thickness>           a white line of that many pixels across the whole width, on
                                     black, at a third of the height (a thin drawing)
          dot=<size>                 a white square of that many pixels on black, at a third of
                                     the width and of the height (a small drawing)
      --fault <name>                 misbehave on purpose:
          no-hello                   never send hello
          wrong-protocol             hello with protocol version 99
          garbage-hello              a line that is not JSON before hello
          load-error                 every load fails with an error text
          hang-on-load               never answer a load
          crash-on-load              die by a signal during a load
          crash-after-frames=<n>     die by a signal after n frames
          exit-after-frames=<n>      leave with status 3 after n frames
          hang-after-frames=<n>      stop the render thread for ever after n frames
          garbage-after-frames=<n>   a line that is not JSON after n frames
          deep-line=<depth>          after 3 frames, a log line with arrays nested <depth> deep
          no-reply=<type>            read requests of this type and never answer them
          no-set-muted               refuse setMuted, like an engine without live sound control
          fatal-after-frames=<n>     a fatal error event after n frames, then exit status 1
          slow-frames=<ms>           every frame takes this long
          slow-load=<ms>             every load takes this long
          grow-on-load=<MB>          take this much memory during a load (8 MB every 20 ms) and keep it
          grow-while-running=<MB>    from the tenth frame on take 8 MB per frame up to this much
          frames-fail-after=<n>      after n frames of a load every further frame fails (the host stays)
          frames-fail-from-load=<n>  from the n-th load on every frame fails (the host stays)
          still-after-frames=<n>     after n frames of a load the picture stops changing: no further
                                     frame, and the ticks are counted as unchanged in stats
          wrong-surface-size         surfaces 16 pixels wider than announced
          ignore-eof                 keep running when standard input closes
          ignore-term                ignore SIGTERM
    """

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n" + usage + "\n").utf8))
    exit(64)
}

/// Everything happens in a function so that no state is a main-actor global: the engine and the
/// runtime are used from the runtime's render queue.
/// `--audio-ring-helper <path>`: what the agent's audio helper does with the control fields,
/// with a tone in place of the system's sound. A second process for the tests of the ring.
func runRingHelper(path: String) -> Never {
    let file: AudioRingFile
    do {
        file = try AudioRingFile.openForWriting(at: path)
    } catch {
        FileHandle.standardError.write(Data("scenehost-test: \(error)\n".utf8))
        exit(2)
    }
    let control = file.control
    control.setHelper(state: .idle, permission: .granted)
    let source: AudioTestSource
    do {
        source = try AudioTestSource(signal: .tones(frequencies: [440], dBFS: -12), sampleRate: 48000)
    } catch {
        exit(2)
    }
    let pump = AudioRingPump(file: file, source: source)
    let started = Date()
    var capturing = false
    while Date().timeIntervalSince(started) < 30 {
        if getppid() == 1 { break }
        let wanted = control.wanted
        if wanted, !capturing {
            pump.start()
            capturing = true
            control.setHelper(state: .capturing, permission: .granted)
        } else if !wanted, capturing {
            pump.stop()
            control.setHelper(state: .notRunning, permission: .granted, pid: 0)
            exit(0)
        }
        usleep(2000)
    }
    if capturing { pump.stop() }
    control.setHelper(state: .failed, permission: .granted, errorCode: -1, pid: 0)
    exit(3)
}

func runTestHost() -> Never {
    let all = Array(CommandLine.arguments.dropFirst())
    if all.count == 2, all[0] == "--audio-ring-helper" { runRingHelper(path: all[1]) }
    var hostOptions: HostOptions
    var rest: [String]
    do {
        (hostOptions, rest) = try HostOptions.parse(Array(CommandLine.arguments.dropFirst()))
    } catch {
        fail("scenehost-test: \(error)")
    }

    let engine = PatternEngine()
    var index = 0
    while index < rest.count {
        if rest[index] == "--log-ports-every", index + 1 < rest.count, let every = Int(rest[index + 1]), every > 0 {
            engine.logPortsEvery = every
            index += 2
            continue
        }
        if rest[index] == "--takes", index + 1 < rest.count {
            switch rest[index + 1] {
            case "all": engine.takes = HostTake.all
            case "none": engine.takes = []
            default:
                let names = rest[index + 1].split(separator: ",").map(String.init)
                guard names.allSatisfy(HostTake.all.contains) else { fail("scenehost-test: --takes cannot use \(rest[index + 1])") }
                engine.takes = names
            }
            index += 2
            continue
        }
        if rest[index] == "--scene-size", index + 1 < rest.count {
            let parts = rest[index + 1].split(separator: "x").compactMap { Int($0) }
            guard parts.count == 2, parts.allSatisfy({ $0 >= 1 && $0 <= 32768 }) else {
                fail("scenehost-test: --scene-size needs <W>x<H>")
            }
            engine.sceneSize = (parts[0], parts[1])
            index += 2
            continue
        }
        if rest[index] == "--issues" || rest[index] == "--unresolved", index + 1 < rest.count {
            guard let count = Int(rest[index + 1]), (0...1000).contains(count) else { fail("scenehost-test: \(rest[index]) needs a number") }
            if rest[index] == "--issues" { engine.reportedIssues = count } else { engine.reportedUnresolved = count }
            index += 2
            continue
        }
        if rest[index] == "--reads-audio" {
            engine.readsAudio = true
            index += 1
            continue
        }
        if rest[index] == "--fail-items", index + 1 < rest.count {
            guard !rest[index + 1].isEmpty else { fail("scenehost-test: --fail-items needs a text") }
            engine.failingItems = rest[index + 1]
            index += 2
            continue
        }
        if rest[index] == "--picture", index + 1 < rest.count {
            let parts = rest[index + 1].split(separator: "=", maxSplits: 1).map(String.init)
            switch (parts[0], parts.count == 2 ? parts[1] : nil) {
            case ("flat", nil):
                engine.picture = .flat(0, 0, 0)
            case ("flat", let text?):
                let colour = text.split(separator: ",").compactMap { UInt8($0) }
                guard colour.count == 3, text.split(separator: ",").count == 3 else {
                    fail("scenehost-test: --picture flat=<r>,<g>,<b> needs three numbers from 0 to 255")
                }
                engine.picture = .flat(colour[0], colour[1], colour[2])
            case ("flat-for", let text?):
                guard let seconds = Double(text), seconds >= 0, seconds <= 3600 else {
                    fail("scenehost-test: --picture flat-for=<seconds> needs a number of seconds")
                }
                engine.picture = .flatFor(seconds: seconds)
            case ("line", let text?):
                guard let thickness = Int(text), thickness >= 1, thickness <= 16_384 else {
                    fail("scenehost-test: --picture line=<thickness> needs a number of pixels, 1 or more")
                }
                engine.picture = .line(thickness: thickness)
            case ("dot", let text?):
                guard let size = Int(text), size >= 1, size <= 16_384 else {
                    fail("scenehost-test: --picture dot=<size> needs a number of pixels, 1 or more")
                }
                engine.picture = .dot(size: size)
            default:
                fail("scenehost-test: --picture cannot use \(rest[index + 1])")
            }
            index += 2
            continue
        }
        if rest[index] == "--footprint-budget", index + 1 < rest.count {
            // An option of the second real host, which the agent gives to every host of that
            // engine. This host has no budget of its own; it takes the option so that it can
            // stand in for that engine.
            guard UInt64(rest[index + 1]) != nil else { fail("scenehost-test: --footprint-budget needs a number") }
            index += 2
            continue
        }
        if rest[index] == "--rate-range", index + 1 < rest.count {
            let parts = rest[index + 1].split(separator: "-").compactMap { Double($0) }
            guard parts.count == 2, parts[0] > 0, parts[0] <= parts[1] else { fail("scenehost-test: --rate-range needs <min>-<max>") }
            engine.rateRange = parts[0]...parts[1]
            index += 2
            continue
        }
        guard rest[index] == "--fault", index + 1 < rest.count else { fail("scenehost-test: unknown argument \(rest[index])") }
        let fault = rest[index + 1]
        let parts = fault.split(separator: "=", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0] == "no-reply" {
            hostOptions.faults.unansweredRequestType = parts[1]
            index += 2
            continue
        }
        if fault == "no-set-muted" {
            engine.refusesSetMuted = true
            index += 2
            continue
        }
        let number = parts.count == 2 ? Int(parts[1]) : nil
        if parts.count == 2, number == nil { fail("scenehost-test: \(fault) needs a number") }
        switch (parts[0], number) {
        case ("no-hello", nil): hostOptions.faults.suppressHello = true
        case ("wrong-protocol", nil): hostOptions.faults.helloProtocolVersion = 99
        case ("garbage-hello", nil): hostOptions.faults.garbageBeforeHello = true
        case ("ignore-eof", nil): hostOptions.faults.ignoreEndOfInput = true
        case ("ignore-term", nil): hostOptions.faults.ignoreTermination = true
        case ("wrong-surface-size", nil): hostOptions.faults.surfaceWidthError = 16
        case ("load-error", nil): engine.fault = .loadError
        case ("hang-on-load", nil): engine.fault = .hangOnLoad
        case ("crash-on-load", nil): engine.fault = .crashOnLoad
        case ("crash-after-frames", let count?): engine.fault = .crashAfterFrames(count)
        case ("exit-after-frames", let count?): engine.fault = .exitAfterFrames(count)
        case ("hang-after-frames", let count?): engine.fault = .hangAfterFrames(count)
        case ("garbage-after-frames", let count?): engine.fault = .garbageAfterFrames(count)
        case ("deep-line", let depth?): engine.fault = .deepLine(depth: depth)
        case ("fatal-after-frames", let count?): engine.fault = .fatalAfterFrames(count)
        case ("slow-frames", let milliseconds?): engine.fault = .slowFrames(milliseconds: milliseconds)
        case ("slow-load", let milliseconds?): engine.fault = .slowLoad(milliseconds: milliseconds)
        case ("grow-on-load", let megabytes?) where (1...2048).contains(megabytes): engine.fault = .growOnLoad(megabytes: megabytes)
        case ("grow-while-running", let megabytes?) where (1...2048).contains(megabytes):
            engine.fault = .growWhileRunning(megabytes: megabytes)
        case ("frames-fail-after", let count?): engine.fault = .framesFailAfter(count)
        case ("frames-fail-from-load", let number?): engine.fault = .framesFailFromLoad(number)
        case ("still-after-frames", let count?): engine.fault = .stillAfterFrames(count)
        default: fail("scenehost-test: unknown fault \(fault)")
        }
        index += 2
    }

    let runtime = SceneHostRuntime(engine: engine, options: hostOptions)
    engine.emitRawLine = { [runtime] in runtime.emitRawLine($0) }
    engine.log = { [runtime] in runtime.log(.info, $0) }
    engine.reportFatal = { [runtime] in runtime.fatal($0) }
    runtime.run()
}

@main
enum TestHostMain {
    static func main() {
        runTestHost()
    }
}
