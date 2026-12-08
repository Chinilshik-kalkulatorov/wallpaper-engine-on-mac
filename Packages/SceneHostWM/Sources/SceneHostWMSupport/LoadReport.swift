import Foundation
import SceneHostProtocol

/// One file a layer names and the engine's file space lacks, from the capability probe.
public struct MissingFile: Sendable, Equatable {
    public var layer: String
    /// Scene object id, or nil for a file the scene as a whole asks for (the stock bloom
    /// materials, for example).
    public var object: Int?
    public var path: String

    public init(layer: String = "", object: Int?, path: String) {
        self.layer = layer
        self.object = object
        self.path = path
    }
}

/// The answer of the engine's parse-only capability probe (`owe_scene_capability_probe`):
/// `{"read_error","failure_stage","failure_reason","missing_files":[{"layer","object_id","path"}]}`.
public struct CapabilityAnswer: Sendable, Equatable {
    public var readError = ""
    public var failureStage = ""
    public var failureReason = ""
    public var missing: [MissingFile] = []

    public init() {}

    public static func parse(_ text: String) -> CapabilityAnswer? {
        guard let root = JSONValue.parse(text), case .object = root else { return nil }
        var answer = CapabilityAnswer()
        answer.readError = root["read_error"].stringValue ?? ""
        answer.failureStage = root["failure_stage"].stringValue ?? ""
        answer.failureReason = root["failure_reason"].stringValue ?? ""
        for entry in root["missing_files"].arrayValue ?? [] {
            guard let path = entry["path"].stringValue, !path.isEmpty else { continue }
            let id = entry["object_id"].intValue
            answer.missing.append(MissingFile(layer: entry["layer"].stringValue ?? "", object: (id ?? -1) >= 0 ? id : nil, path: path))
        }
        return answer
    }

    /// Why the engine would refuse the item, or nil when the probe found no refusal.
    public var refusal: String? {
        if !readError.isEmpty { return "the engine cannot read the item: \(readError)" }
        if !failureStage.isEmpty {
            return "the engine cannot draw this scene (\(failureStage))" + (failureReason.isEmpty ? "" : ": \(failureReason)")
        }
        return nil
    }
}

/// One line of the engine's log. The engine has two levels: 0 information, 1 error.
public struct EngineLogLine: Sendable, Equatable {
    public var level: Int
    public var text: String

    public init(level: Int, text: String) {
        self.level = level
        self.text = text
    }

    public var isError: Bool { level >= 1 }
    /// The first line, cut to a length that fits a report.
    public var summary: String { EngineLogLine.summary(of: text) }

    public static func summary(of text: String, limit: Int = 300) -> String {
        let first = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return first.count > limit ? String(first.prefix(limit)) + "..." : first
    }
}

/// What the engine's parser set out to build and what it built (engine patch 0003,
/// `owe_dg_load_report`). These numbers, not the log, decide whether a load counts.
public struct EngineLoadCounts: Sendable, Equatable {
    public var canvasWidth: Int
    public var canvasHeight: Int
    public var drawableObjects: Int
    public var drawableBuilt: Int
    public var objectsFailed: Int
    public var entriesIgnored: Int
    /// Drawable objects that count as built although a part of them was left out (engine patch
    /// 0018): a mesh of a model whose material cannot be loaded, a texture slot left unbound.
    public var objectsIncomplete: Int

    public init(canvasWidth: Int, canvasHeight: Int, drawableObjects: Int, drawableBuilt: Int, objectsFailed: Int,
                entriesIgnored: Int, objectsIncomplete: Int = 0) {
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.drawableObjects = drawableObjects
        self.drawableBuilt = drawableBuilt
        self.objectsFailed = objectsFailed
        self.entriesIgnored = entriesIgnored
        self.objectsIncomplete = objectsIncomplete
    }
}

/// Turns what the engine said about a load into the fields of the `loaded` event.
///
/// Three sources, in order of trust: the counts of patch 0003 (numbers), the capability probe
/// (which file of which object is missing) and the log (the engine's own words for a failure).
/// The log only supplies texts: no decision depends on its wording.
public enum LoadReportBuilder {
    public struct Report: Sendable, Equatable {
        public var issues: [LoadIssue] = []
        public var unresolved: [String] = []
        public var diagnostics: [String] = []
    }

    /// The issue kind of protocol v1 for a resource path of Wallpaper Engine's layout.
    public static func kind(forPath path: String) -> String {
        let lower = path.lowercased()
        func has(_ part: String) -> Bool { lower.hasPrefix(part) || lower.contains("/" + part) }
        if has("fonts/") || lower.hasSuffix(".ttf") || lower.hasSuffix(".otf") { return "text" }
        if lower.hasPrefix("shaders/") { return "shader" }
        if has("particles/") { return "particle" }
        if has("models/") { return lower.hasSuffix(".mdl") ? "puppet" : "model" }
        if has("shaders/") || lower.hasSuffix(".frag") || lower.hasSuffix(".vert") { return "shader" }
        if has("effects/") { return "effect" }
        if has("sounds/") || [".mp3", ".wav", ".ogg", ".flac", ".m4a"].contains(where: lower.hasSuffix) { return "sound" }
        if has("scripts/") || lower.hasSuffix(".js") { return "script" }
        if [".tex", ".png", ".jpg", ".jpeg", ".gif", ".tga", ".bmp", ".mp4", ".webm"].contains(where: lower.hasSuffix) { return "texture" }
        if isTextureName(path) { return "texture" }
        if has("materials/") { return "material" }
        return "other"
    }

    /// The engine names a texture it found neither as a TEX container nor as a loose picture by
    /// the folder it looked in and the texture's name, without an extension
    /// (`materials/dg_video`; its `ParseLooseAsset`). Material files always carry `.json`.
    static func isTextureName(_ path: String) -> Bool {
        let lower = path.lowercased()
        guard lower.hasPrefix("materials/"), let last = lower.split(separator: "/").last else { return false }
        return !last.contains(".")
    }

    /// The issue kind for a failure the engine described in words.
    static func kind(forReason reason: String) -> String {
        let lower = reason.lowercased()
        for (word, kind) in [("shader", "shader"), ("font", "text"), ("text object", "text"), ("particle", "particle"),
                             ("puppet", "puppet"), ("material", "material"), ("model", "model"), ("texture", "texture"),
                             ("image", "texture"), ("effect", "effect"), ("sound", "sound"), ("script", "script"),
                             ("pipeline", "pipeline"), ("render target", "target")] where lower.contains(word) {
            return kind
        }
        return "other"
    }

    private static func message(forMissing file: MissingFile) -> String {
        if isTextureName(file.path) { return "texture not found: \(file.path).tex (and no picture file of that name)" }
        let kind = kind(forPath: file.path)
        return "\(kind == "other" ? "file" : kind) not found: \(file.path)"
    }

    /// Lines that only repeat, in the engine's internals, what the report already says elsewhere.
    private static func isNoise(_ text: String) -> Bool {
        if text.hasPrefix("not found \"") || text.contains("json parse failed") || text.hasPrefix("cannot load bloom material") { return true }
        // A line of a script's stack trace ("    at update (<script>:5:1)"): the error itself is the line before.
        return text.first == " " && text.drop(while: { $0 == " " }).hasPrefix("at ")
    }

    /// Lines that are a failure of one kind by themselves, although the engine goes on and
    /// counts the object as built. "scene file: " begins what the engine says about a member of
    /// the scene file that it cannot take as written and replaces by an assumption (a
    /// `general.orthogonalprojection` that is neither null nor an object).
    ///
    /// Since increment 10 (engine patches 0022 and 0027) two more: a picture a layer names that
    /// cannot be loaded ("texture not loaded: <name> ...": the layer is drawn without it, the
    /// slot reads transparent black) and a model a script's `createLayer` asks for that no
    /// spelling of its path finds ("createLayer: model not found: <path> ..."). The engine says
    /// each once per load.
    private static let standaloneFailures = [("can't play sound", "sound"), ("scene file: ", "other"),
                                             ("texture not loaded: ", "texture"), ("createLayer: model not found: ", "model")]

    /// "texture not loaded: flag (slot 0 of flag); ..." -> "flag" (engine patch 0022).
    public static func unloadedTexture(in text: String) -> String? {
        let prefix = "texture not loaded: "
        guard text.hasPrefix(prefix), let end = text.range(of: " (slot ") else { return nil }
        let name = text[text.index(text.startIndex, offsetBy: prefix.count)..<end.lowerBound]
        return name.isEmpty ? nil : String(name)
    }

    /// "object 30 (missing model) could not be built" -> (30, "missing model").
    static func failedObject(in text: String) -> (id: Int, name: String)? {
        for marker in [") could not be built", ") is not built"] {
            guard text.hasPrefix("object "), let end = text.range(of: marker) else { continue }
            let body = text[text.index(text.startIndex, offsetBy: 7)..<end.lowerBound]
            guard let space = body.firstIndex(of: " "), let id = Int(body[..<space]) else { continue }
            let rest = body[body.index(after: space)...]
            guard rest.hasPrefix("(") else { continue }
            return (id, String(rest.dropFirst()))
        }
        return nil
    }

    /// "object 30 (car) is drawn without 2 part(s) of it" -> (30, "car"): an object the engine
    /// counts as built and draws with a gap (engine patch 0018).
    static func incompleteObject(in text: String) -> (id: Int, name: String)? {
        guard text.hasPrefix("object "), let end = text.range(of: ") is drawn without ") else { return nil }
        let body = text[text.index(text.startIndex, offsetBy: 7)..<end.lowerBound]
        guard let space = body.firstIndex(of: " "), let id = Int(body[..<space]) else { return nil }
        let rest = body[body.index(after: space)...]
        guard rest.hasPrefix("(") else { return nil }
        return (id, String(rest.dropFirst()))
    }

    /// "... shader 'dg_tile' ..." -> "dg_tile".
    static func shaderName(in text: String) -> String? {
        guard let open = text.range(of: "shader '") else { return nil }
        let rest = text[open.upperBound...]
        guard let close = rest.firstIndex(of: "'") else { return nil }
        return String(rest[..<close])
    }

    public static func build(answer: CapabilityAnswer?, log: [EngineLogLine], counts: EngineLoadCounts?,
                             assetsGiven: Bool) -> Report {
        var report = Report()
        let missing = answer?.missing ?? []

        // Files: every path is unresolved; one that belongs to an object is an issue of that
        // object. A file the scene as a whole asks for is an issue only when an assets folder
        // was given: without one, the stock files are expected to be absent.
        var objectsWithMissingFile = Set<Int>()
        for file in missing {
            if !report.unresolved.contains(file.path) { report.unresolved.append(file.path) }
            if let object = file.object {
                objectsWithMissingFile.insert(object)
                report.issues.append(LoadIssue(kind: kind(forPath: file.path), object: object, message: message(forMissing: file)))
            } else if assetsGiven {
                report.issues.append(LoadIssue(kind: kind(forPath: file.path), message: message(forMissing: file)))
            }
        }
        let sceneWide = missing.filter { $0.object == nil }.count
        if sceneWide > 0, !assetsGiven {
            report.diagnostics.append("no assets folder was given: \(sceneWide) stock file(s) the engine asks for with every scene are absent (see unresolved)")
        }

        // The log, for the words. Error lines collect until the engine gives an object up; they
        // are then that object's reason (or are dropped, when the probe already named the file).
        // Lines that no failed object follows are notes.
        var pending: [String] = []
        var failedObjects = 0
        var incompleteObjects = 0
        var shaders = Set<String>(), scripts = Set<String>()
        for line in log where line.isError {
            let text = line.summary
            if text.isEmpty { continue }
            if let object = failedObject(in: text) {
                failedObjects += 1
                if !objectsWithMissingFile.contains(object.id) {
                    let why = pending.isEmpty ? "the engine gave no reason" : pending.joined(separator: "; ")
                    report.issues.append(LoadIssue(kind: pending.isEmpty ? "other" : kind(forReason: why), object: object.id,
                                                   message: "object \(object.id) (\(object.name)) was not built: \(why)"))
                }
                pending = []
                continue
            }
            if let object = incompleteObject(in: text) {
                // Built, and drawn with a gap: the lines before say what is missing.
                incompleteObjects += 1
                let why = pending.isEmpty ? "the engine gave no reason" : pending.joined(separator: "; ")
                report.issues.append(LoadIssue(kind: pending.isEmpty ? "other" : kind(forReason: why), object: object.id,
                                               message: "object \(object.id) (\(object.name)) is drawn without a part of it: \(why)"))
                pending = []
                continue
            }
            if let name = shaderName(in: text), text.contains("could not be translated") || text.contains("failed to compile") {
                // Two lines per broken shader: the compiler's and the parser's. The second one
                // says what is drawn instead and replaces the first.
                if let at = report.issues.firstIndex(where: { $0.kind == "shader" && $0.message.contains("'\(name)'") }) {
                    if text.contains("could not be translated") { report.issues[at].message = text }
                } else if shaders.insert(name).inserted {
                    report.issues.append(LoadIssue(kind: "shader", message: text))
                }
                continue
            }
            if text.hasPrefix("script error") {
                if scripts.insert(text).inserted, scripts.count <= 10 { report.issues.append(LoadIssue(kind: "script", message: text)) }
                continue
            }
            if let failure = standaloneFailures.first(where: { text.hasPrefix($0.0) }) {
                // A texture the probe already named as a missing file is that file's issue: the
                // renderer's line about the same texture would name it a second time.
                if let name = unloadedTexture(in: text), report.unresolved.contains("materials/\(name)") { continue }
                if !report.issues.contains(where: { $0.message == text }) { report.issues.append(LoadIssue(kind: failure.1, message: text)) }
                continue
            }
            if isNoise(text) || pending.contains(text) { continue }
            pending.append(text)
        }
        report.diagnostics.append(contentsOf: pending.prefix(30).map { "engine: \($0)" })
        if pending.count > 30 { report.diagnostics.append("engine: \(pending.count - 30) more log line(s) left out") }

        if let counts {
            if counts.objectsFailed > failedObjects {
                report.issues.append(LoadIssue(kind: "other", message: "\(counts.objectsFailed - failedObjects) more object(s) could not be built; the engine's log does not say which"))
            }
            if counts.objectsIncomplete > incompleteObjects {
                report.issues.append(LoadIssue(kind: "other", message: "\(counts.objectsIncomplete - incompleteObjects) more object(s) are drawn without a part of them; the engine's log does not say which"))
            }
            if counts.entriesIgnored > 0 {
                report.issues.append(LoadIssue(kind: "other", message: "\(counts.entriesIgnored) entr\(counts.entriesIgnored == 1 ? "y" : "ies") of the scene's object list ignored: the key that says what the object is (image, particle, text, ...) holds nothing the engine can use"))
            }
        }
        return report
    }

    /// The largest authored width or height that is taken for real (twice a Metal texture side).
    public static let maximumCanvasSide = 32768

    /// Why a load that the engine parsed still counts as failed, or nil. A host must not report
    /// an empty picture as a success.
    public static func refusal(counts: EngineLoadCounts, issues: [LoadIssue]) -> String? {
        // A damaged authored size: the engine draws such a scene as its clear colour (negative or
        // absurdly large) or as flat colours (zero), and counts every object as built.
        if counts.canvasWidth <= 0 || counts.canvasHeight <= 0 || counts.canvasWidth > maximumCanvasSide || counts.canvasHeight > maximumCanvasSide {
            return "the scene's authored size \(counts.canvasWidth) x \(counts.canvasHeight) is not usable (general.orthogonalprojection in the scene file)"
        }
        if counts.drawableObjects == 0 {
            return "the scene has no image, model, text or particle object that is shown: there is nothing to draw"
        }
        if counts.drawableBuilt == 0 {
            let first = issues.prefix(3).map(\.message).joined(separator: "; ")
            return "the scene produced nothing: none of its \(counts.drawableObjects) drawable object(s) could be built"
                + (first.isEmpty ? "" : " (\(first))")
        }
        return nil
    }
}
