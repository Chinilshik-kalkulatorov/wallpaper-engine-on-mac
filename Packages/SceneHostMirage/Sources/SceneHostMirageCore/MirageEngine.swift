import Foundation
import IOSurface
import Metal
@preconcurrency import MirageRender
import SceneHostProtocol
import SceneHostRuntime
@preconcurrency import WEKit   // the vendored engine's module, not Driftglass's Packages/WEKit

/// The mirage renderer as a `SceneEngine`.
///
/// What it does not do, on purpose: open a window, touch the network, capture audio, or write
/// anywhere but the cache and storage directories the client named. Scene sound is created only
/// when the load says `muted: false`.
///
/// Used from the runtime's render queue only.
public final class MirageEngine: SceneEngine {
    /// Upstream commit and the number of our patch set (vendor/mirage/PROVENANCE.md).
    public static let engineVersion = "a0c3335+driftglass.3"
    /// The version of this host program, the application's (`--version`, `--help`).
    public static let hostVersion = "1.1.1"

    public let name = "mirage"
    public let version = MirageEngine.engineVersion
    /// The panel of this Mac. Never the 2x backing size.
    public let maximumWidth = 2560
    public let maximumHeight = 1664

    /// Receives messages for the client's log. Set by the host's main function.
    public var log: (LogLevel, String) -> Void = { _, _ in }

    private var context: RenderContext?
    private var renderer: SceneRenderer?
    private var targets: [MTLTexture] = []
    private var sound: WallpaperSoundPlayer?
    private var soundObjects: [WESceneObject] = []
    /// What a later `setMuted(false)` needs to build the sound player of the loaded scene.
    private var soundSource: (locator: AssetLocator, workshopId: String?, objects: [WESceneObject])?
    /// User properties bound in `scene.json` at a place the engine reads only while it builds the
    /// scene, by property name, with the keys they are bound at (`propertiesNeedingReload`).
    private var reloadBindings: [String: Set<String>] = [:]
    private var reportedPipelineFailures = 0
    private var reportedScriptDiagnostics = 0
    /// The `scriptSoundStatesVersion` last handed to the sound player.
    private var appliedSoundStates = -1
    /// Loudness of the scene's sound while it is not muted (`setVolume`, `volume` in `load`).
    private var volume: Float = 1

    public init() {}

    /// The optional parts of protocol v1 this engine has (SceneHostKit README, "Optional parts"):
    /// the sound switch and its level (the engine's sound player has an application volume that
    /// is multiplied into every sound object), the rate of the scene clock (everything the engine
    /// draws is driven by the time it is handed, video textures included, so the runtime's clock
    /// is all there is to it; the sound players keep their own speed) and a new frame rate
    /// without a load (the runtime's timer). Not taken: `scaling`, `flip` and `scale`. The
    /// engine draws a scene one way only, covering the output (`scaleToOutput`), and has no
    /// mirror and no render scale; the client does these three with its layer and the size it
    /// asks for. Not taken either: `buttons` (see `setPointer`).
    public var takes: [String] { [HostTake.setMuted, HostTake.setVolume, HostTake.setRate, HostTake.fps] }

    // MARK: Load

    public func load(_ parameters: LoadParameters, surfaces: [SurfaceHandle]) -> EngineLoadResult {
        unload()
        volume = Float(min(1, max(0, parameters.options.volume ?? 1)))
        let fileManager = FileManager.default

        // Storage first: nothing in the engine may write before it knows where.
        var cacheDirectory: URL?
        if let path = parameters.cacheDirectory {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            do {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                return .failure("the cache directory cannot be used: \(error.localizedDescription)")
            }
            cacheDirectory = url
        }
        var storageDirectory: URL?
        if let path = parameters.storageDirectory {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            do {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                return .failure("the storage directory cannot be used: \(error.localizedDescription)")
            }
            storageDirectory = url
        }
        EngineStorage.configure(cacheDirectory: cacheDirectory, scriptStorageDirectory: storageDirectory)

        var notes: [String] = []
        var fallbackDirectory: URL?
        if let cacheDirectory {
            do {
                fallbackDirectory = try EmbeddedEngineAssets.install(inCacheDirectory: cacheDirectory)
            } catch {
                return .failure("the engine's own assets could not be written to the cache directory: \(error.localizedDescription)")
            }
            Self.removeStaleVideoFiles(in: cacheDirectory)
        } else {
            notes.append("no cache directory: no shader cache, no video textures, no packaged sound, no engine fallback shaders")
        }

        // The item.
        let itemDirectory = URL(fileURLWithPath: parameters.item, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: itemDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure("item folder not found: \(parameters.item)")
        }
        var project: WEProject
        do {
            project = try WEProject.load(directory: itemDirectory)
        } catch {
            return .failure("project.json cannot be read: \(error.localizedDescription)")
        }
        // Which items are scenes: the rule of increment 5 (`SceneKindRule`). The engine's own
        // reader knows a scene only by its `type`, so a project that is a scene by its `file`
        // is handed to the engine with the type written in.
        switch SceneKindRule.decide(project: project.raw) {
        case .scene:
            if project.kind != .scene, case .object(var members) = project.raw {
                members["type"] = .string("scene")
                project = WEProject(directory: itemDirectory, json: .object(members))
                notes.append("project.json names no type: a scene by its file \"\(project.file)\"")
            }
        case .declaredOther(let word):
            return .failure("not a scene item (project.json says type \"\(word)\")")
        case .notAScene(let reason):
            return .failure("not a scene item (\(reason))")
        }
        guard project.kind == .scene else {
            return .failure("not a scene item (project.json says type \"\(project.raw["type"].string ?? "")\")")
        }

        // The assets root is always explicit. There is no search for one.
        var assetsDirectories: [URL] = []
        if let path = parameters.assets {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                return .failure("assets folder not found: \(path)")
            }
            assetsDirectories = [url]
        } else {
            notes.append("no assets folder was given: only what the item itself contains can be drawn")
        }

        let locator: AssetLocator
        do {
            locator = try AssetLocator(project: project, assetsDirectories: assetsDirectories,
                                       fallbackDirectory: fallbackDirectory)
        } catch {
            return .failure("the item's package cannot be read: \(error)")
        }

        // A damaged authored size: the engine would substitute a size of its own (the extent of
        // the objects, or 1920x1080) or clamp it, and draw part of the canvas as if all were well.
        if let refusal = Self.authoredSizeRefusal(locator.json(project.file)) {
            var result = EngineLoadResult.failure(refusal)
            result.unresolved = locator.unresolvedPaths
            return result
        }

        var overrides: [String: JSON] = [:]
        let declared = Set(project.properties.map(\.name))
        for (name, value) in parameters.properties {
            overrides[name] = Self.engineJSON(value)
            if !declared.contains(name) { notes.append("override for a property the project does not declare: \(name)") }
        }

        let newRenderer: SceneRenderer
        let renderContext: RenderContext
        do {
            if let context {
                renderContext = context
            } else {
                renderContext = try RenderContext()
                context = renderContext
            }
            newRenderer = try SceneRenderer(project: project, locator: locator, context: renderContext,
                                            propertyOverrides: overrides,
                                            outputSize: (parameters.width, parameters.height), scaleToOutput: true)
        } catch {
            var result = EngineLoadResult.failure("the scene could not be set up: \(error)")
            result.unresolved = locator.unresolvedPaths
            return result
        }

        // Metal textures on top of the client's surfaces.
        var newTargets: [MTLTexture] = []
        for (index, handle) in surfaces.enumerated() {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: handle.width,
                                                                      height: handle.height, mipmapped: false)
            descriptor.usage = [.renderTarget]
            guard let texture = renderContext.device.makeTexture(descriptor: descriptor, iosurface: handle.surface, plane: 0) else {
                return .failure("no Metal texture for surface \(index)")
            }
            texture.label = "driftglass.surface.\(index)"
            newTargets.append(texture)
        }

        // One frame before the load is reported: render pipelines are only created when a pass is
        // first drawn, so only now is it known whether every pass can draw at all.
        var warmUpError: String?
        if let first = newTargets.first, let commandBuffer = renderContext.commandQueue.makeCommandBuffer() {
            newRenderer.render(into: first, time: 0, commandBuffer: commandBuffer)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            if let error = commandBuffer.error { warmUpError = "the first frame failed on the GPU: \(error.localizedDescription)" }
        } else {
            warmUpError = "no command buffer for the first frame"
        }

        let report = newRenderer.loadReport
        var result = EngineLoadResult(ok: true)
        result.sceneWidth = newRenderer.sceneWidth
        result.sceneHeight = newRenderer.sceneHeight
        result.drawableObjects = report.drawableObjects
        result.layersBuilt = report.layersBuilt
        result.unresolved = locator.unresolvedPaths
        result.issues = report.issues.map { LoadIssue(kind: $0.kind.rawValue, object: $0.objectID, message: $0.message) }
        result.diagnostics = notes + report.notes + newRenderer.scriptDiagnostics
        if newRenderer.usesAudioSpectrum {
            result.diagnostics.append("the scene reads the audio spectrum; this host has no audio capture, the spectrum stays silent")
        }
        result.properties = Self.declaredProperties(of: project, store: newRenderer.store)

        let soundObjects = newRenderer.scene.objects.filter { $0.kind == .sound }
        if !soundObjects.isEmpty, parameters.muted {
            result.diagnostics.append("\(soundObjects.count) sound object(s) not played: the load asked for muted")
        }

        if let warmUpError {
            result.ok = false
            result.error = warmUpError
        } else if report.drawableObjects == 0 {
            let models = report.issues.filter { $0.kind == .model }.count
            result.ok = false
            result.error = "the scene has no image, text or particle object: there is nothing to draw"
                + (models > 0 ? " (it has \(models) 3D model object(s), and this engine has no model renderer)" : "")
        } else if report.producedNothing {
            let first = report.issues.prefix(3).map(\.message).joined(separator: "; ")
            result.ok = false
            result.error = "the scene produced nothing: none of its \(report.drawableObjects) drawable object(s) could be built"
                + (first.isEmpty ? "" : " (\(first))")
        }
        guard result.ok else { return result }

        renderer = newRenderer
        targets = newTargets
        reportedPipelineFailures = newRenderer.pipelineFailures.count
        reportedScriptDiagnostics = newRenderer.scriptDiagnostics.count
        soundSource = (locator, project.workshopId, soundObjects)
        reloadBindings = Self.buildTimeBindings(in: newRenderer.scene.raw)

        if !soundObjects.isEmpty, !parameters.muted {
            let player = startSound()
            result.diagnostics.append("\(soundObjects.count) sound object(s) playing")
            for line in player?.diagnostics ?? [] {
                result.issues.append(LoadIssue(kind: "sound", message: line))
            }
        }
        return result
    }

    /// Builds and starts the sound player of the loaded scene. Nil when the scene has no sound
    /// object or nothing is loaded.
    @discardableResult
    private func startSound() -> WallpaperSoundPlayer? {
        guard let renderer, let source = soundSource, !source.objects.isEmpty else { return nil }
        let player = WallpaperSoundPlayer(locator: source.locator, workshopId: source.workshopId)
        for object in source.objects {
            player.add(paths: object.sounds, mode: object.playbackMode ?? "loop",
                       volume: object.volume.resolveFloat(renderer.store, default: 1),
                       minTime: object.raw["mintime"].double ?? 0, maxTime: object.raw["maxtime"].double ?? 0,
                       startSilent: object.raw["startsilent"].bool ?? false, name: object.scriptName)
        }
        player.setVolume(volume, muted: false)
        player.start()
        // What the scene's scripts already said about their sound layers (ISoundLayer).
        for (name, state) in renderer.scriptSoundStates { player.setScriptState(state, forObjectNamed: name) }
        appliedSoundStates = renderer.scriptSoundStatesVersion
        sound = player
        soundObjects = source.objects
        return player
    }

    // MARK: What only a load can change

    /// Keys of `scene.json` whose value the engine resolves again for every frame, so a user
    /// property bound there shows at once: the object fields read in `SceneRenderer`'s frame
    /// path and the scene's general values. A binding below `constantshadervalues` is live too
    /// (uniforms are filled per pass and frame). Every other place (`size`, `text`, `image`,
    /// `combos`, a texture slot, ...) is read while the scene is built.
    public static let liveBindingKeys: Set<String> = [
        "origin", "scale", "angles", "alpha", "color", "brightness", "visible", "parallaxdepth", "volume",
        "rate", "blend",
        "clearcolor", "zoom", "ambientcolor", "skylightcolor",
        "cameraparallax", "cameraparallaxamount", "cameraparallaxdelay", "cameraparallaxmouseinfluence",
    ]

    /// Walks `scene.json` and returns, per user property, the keys it is bound at where the engine
    /// reads the value only while it builds the scene. Without recursion on the call stack.
    public static func buildTimeBindings(in scene: JSON) -> [String: Set<String>] {
        var found: [String: Set<String>] = [:]
        var stack: [(value: JSON, key: String, live: Bool)] = [(scene, "", false)]
        while let (value, key, live) = stack.popLast() {
            switch value {
            case .object(let fields):
                if let user = fields["user"] {
                    let name: String?
                    switch user {
                    case .string(let text): name = text
                    case .object: name = user["name"].string
                    default: name = nil
                    }
                    if let name, !name.isEmpty, !live, !liveBindingKeys.contains(key.lowercased()) {
                        found[name, default: []].insert(key.isEmpty ? "(scene)" : key)
                    }
                }
                // The value of a binding, its script and the script's own properties are not places
                // of the scene.
                let isBinding = fields["user"] != nil || fields["script"] != nil
                for (childKey, child) in fields where childKey != "user" {
                    if isBinding, childKey == "value" || childKey == "script" || childKey == "scriptproperties" { continue }
                    stack.append((child, childKey, live || childKey.lowercased() == "constantshadervalues"))
                }
            case .array(let items):
                for item in items { stack.append((item, key, live)) }
            default:
                break
            }
        }
        return found
    }

    public func propertiesNeedingReload(among names: [String]) -> [String] {
        names.filter { reloadBindings[$0] != nil }.sorted()
    }

    /// Scene sound while the scene runs: switched on by building the sound player then (the same
    /// one a load with `muted: false` builds), switched off by stopping and releasing it, so a
    /// muted host holds no audio device. A scene without sound objects takes either value.
    public func setMuted(_ muted: Bool) throws {
        guard renderer != nil else { throw EngineFailure("no scene is loaded") }
        if muted {
            guard sound != nil else { return }
            sound?.stop()
            sound = nil
            soundObjects = []
            log(.info, "scene sound switched off")
        } else {
            guard sound == nil else { return }
            if let player = startSound() {
                log(.info, "scene sound switched on: \(soundObjects.count) sound object(s) playing")
                for line in player.diagnostics { log(.warning, "sound: \(line)") }
            } else {
                log(.info, "scene sound switched on: the scene has no sound object")
            }
        }
    }

    /// The level of the scene's own sound, 0 to 1, multiplied into the volume of every sound
    /// object. Kept while the sound is off, for the player a later `setMuted(false)` builds.
    public func setVolume(_ volume: Double) throws {
        guard renderer != nil else { throw EngineFailure("no scene is loaded") }
        self.volume = Float(min(1, max(0, volume)))
        sound?.setVolume(self.volume, muted: false)
        log(.info, "scene sound volume \(String(format: "%.2f", self.volume))"
            + (sound == nil ? " (the sound is off; kept for when it is switched on)" : ""))
    }

    /// A video texture writes its MP4 below `<cache>/video` while it plays and removes it when it
    /// is released. A host that was killed leaves the file behind; it is removed at the next load.
    private static func removeStaleVideoFiles(in cacheDirectory: URL) {
        let directory = cacheDirectory.appendingPathComponent("video", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix("mirage-video-") && file.pathExtension == "mp4" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Frames

    public func render(surfaceIndex: Int, time: Double,
                       completion: @escaping @Sendable (Result<FrameTimings, EngineFailure>) -> Void) {
        guard let renderer, let context, targets.indices.contains(surfaceIndex) else {
            return completion(.failure(EngineFailure("no scene is loaded")))
        }
        guard let commandBuffer = context.commandQueue.makeCommandBuffer() else {
            return completion(.failure(EngineFailure("no command buffer")))
        }
        if let sound {
            sound.setObjectVolumes(soundObjects.map { $0.volume.resolveFloat(renderer.store, default: 1) })
            sound.update(time: time)
        }
        renderer.render(into: targets[surfaceIndex], time: time, commandBuffer: commandBuffer)
        // A script's play(), pause() or stop() of a sound layer, this frame (ISoundLayer).
        if renderer.scriptSoundStatesVersion != appliedSoundStates {
            appliedSoundStates = renderer.scriptSoundStatesVersion
            if let sound {
                for (name, state) in renderer.scriptSoundStates { sound.setScriptState(state, forObjectNamed: name) }
            }
        }
        commandBuffer.addCompletedHandler { buffer in
            if let error = buffer.error {
                completion(.failure(EngineFailure("GPU error: \(error.localizedDescription)")))
            } else {
                let gpu = buffer.gpuEndTime - buffer.gpuStartTime
                completion(.success(FrameTimings(gpuMilliseconds: gpu.isFinite && gpu > 0 ? gpu * 1000 : 0)))
            }
        }
        commandBuffer.commit()

        // Problems that only show while the scene runs go to the client's log, once each.
        let failures = renderer.pipelineFailures
        if failures.count > reportedPipelineFailures {
            for line in failures[reportedPipelineFailures...] { log(.error, line) }
            reportedPipelineFailures = failures.count
        }
        let scriptLines = renderer.scriptDiagnostics
        if scriptLines.count > reportedScriptDiagnostics {
            for line in scriptLines[reportedScriptDiagnostics...].prefix(20) { log(.info, "script: \(line)") }
            reportedScriptDiagnostics = scriptLines.count
        }
    }

    // MARK: Controls

    public func setProperties(_ properties: [String: JSONValue]) throws {
        guard let renderer else { throw EngineFailure("no scene is loaded") }
        let unknown = properties.keys.filter { renderer.store.definitions[$0] == nil }.sorted()
        guard unknown.isEmpty else {
            throw EngineFailure("the project declares no property named \(unknown.map { "\"\($0)\"" }.joined(separator: ", "))")
        }
        var values: [String: JSON] = [:]
        for (name, value) in properties { values[name] = Self.engineJSON(value) }
        // Taken by the renderer at the top of the next frame.
        renderer.setUserProperties(values)
    }

    /// The engine has a pointer position (parallax, `g_PointerPosition`, the scripts' cursor) and
    /// no button input: it calls no `cursorDown`, `cursorUp` or `cursorClick` of a script. So
    /// `takes` does not list `buttons`, and the runtime always hands 0 here.
    public func setPointer(x: Double, y: Double, buttons: Int) {
        renderer?.pointerPosition = SIMD2(Float(x), Float(y))
    }

    /// Pauses sound and the decoders of video textures, so that a paused host has no wake-ups
    /// of its own (vendor/mirage PROVENANCE.md, change (f)).
    public func setPaused(_ paused: Bool) {
        sound?.setPaused(paused)
        renderer?.textures.setVideoTexturesPaused(paused)
    }

    public func unload() {
        sound?.stop()
        sound = nil
        soundObjects = []
        soundSource = nil
        reloadBindings = [:]
        renderer = nil
        targets = []
        reportedPipelineFailures = 0
        reportedScriptDiagnostics = 0
        appliedSoundStates = -1
    }

    // MARK: Authored size

    /// The largest authored width or height that is taken for real (twice a Metal texture side),
    /// the same limit as the second host's.
    public static let maximumCanvasSide = 32768

    /// Why the scene's authored size (`general.orthogonalprojection`) cannot be used, or nil. A
    /// size that is not a positive whole number up to `maximumCanvasSide` in both directions is
    /// refused; a scene that states no size, or says `auto`, is left to the engine (it then takes
    /// the extent of its objects).
    public static func authoredSizeRefusal(_ scene: JSON?) -> String? {
        let projection = scene?["general"]["orthogonalprojection"] ?? .null
        guard case .object = projection else { return nil }
        if projection["auto"].bool == true { return nil }
        let width = projection["width"], height = projection["height"]
        if width.isNull, height.isNull { return nil }
        func usable(_ value: JSON) -> Bool {
            guard let number = value.double, number.isFinite, number == number.rounded() else { return false }
            return number >= 1 && number <= Double(maximumCanvasSide)
        }
        guard usable(width), usable(height) else {
            func text(_ value: JSON) -> String {
                if let number = value.double { return JSON.numberString(number) }
                return value.isNull ? "none" : "not a number"
            }
            return "the scene's authored size \(text(width)) x \(text(height)) is not usable (general.orthogonalprojection in the scene file; "
                + "1 to \(maximumCanvasSide) in both directions)"
        }
        return nil
    }

    // MARK: Conversions

    public static func engineJSON(_ value: JSONValue) -> JSON {
        switch value {
        case .null: return .null
        case .bool(let bool): return .bool(bool)
        case .number(let number): return .number(number)
        case .string(let string): return .string(string)
        case .array(let values): return .array(values.map(engineJSON))
        case .object(let fields): return .object(fields.mapValues(engineJSON))
        }
    }

    public static func protocolJSON(_ value: JSON) -> JSONValue {
        switch value {
        case .null: return .null
        case .bool(let bool): return .bool(bool)
        case .number(let number): return .number(number)
        case .string(let string): return .string(string)
        case .array(let values): return .array(values.map(protocolJSON))
        case .object(let fields): return .object(fields.mapValues(protocolJSON))
        }
    }

    /// The project's user properties in display order, with the value in effect. Headings and
    /// groups are not values and are left out.
    static func declaredProperties(of project: WEProject, store: PropertyStore) -> [DeclaredProperty] {
        project.properties.filter { !$0.isHeading }.map { property in
            DeclaredProperty(name: property.name,
                             type: property.kind == .unknown ? (project.raw["general"]["properties"][property.name]["type"].string ?? "unknown") : property.kind.rawValue,
                             label: property.displayLabel,
                             value: protocolJSON(store.value(property.name) ?? property.defaultValue),
                             minimum: property.min, maximum: property.max, step: property.step,
                             options: property.options.map { .init(label: $0.label, value: $0.value) })
        }
    }
}
