// Driftglass local addition (not part of upstream mirage). See ../../PROVENANCE.md, change (b).
import Foundation

/// What a scene load really produced. Upstream reports problems only as free text in
/// `SceneRenderer.diagnostics` and still presents a picture of the clear colour; a scene host needs
/// to tell "loaded", "loaded with parts missing" and "produced nothing" apart.
public struct SceneLoadReport {
    public enum Kind: String, CaseIterable {
        case model, material, shader, texture, effect, particle, puppet, text, target, script, pipeline, other
    }

    /// One thing that is missing or failed.
    public struct Issue: Equatable {
        public let kind: Kind
        /// The scene object it belongs to, when known.
        public let objectID: Int?
        public let message: String

        public init(kind: Kind, objectID: Int?, message: String) {
            self.kind = kind
            self.objectID = objectID
            self.message = message
        }
    }

    /// Objects of the scene that are meant to draw: images, texts and particle systems.
    public let drawableObjects: Int
    /// Layers that were built and hold at least one compiled pass. The engine's own bloom layer
    /// is not counted.
    public let layersBuilt: Int
    /// Compiled passes over all built layers.
    public let passesCompiled: Int
    public let issues: [Issue]
    /// Diagnostics that are information, not failures.
    public let notes: [String]

    public init(drawableObjects: Int, layersBuilt: Int, passesCompiled: Int, issues: [Issue], notes: [String]) {
        self.drawableObjects = drawableObjects
        self.layersBuilt = layersBuilt
        self.passesCompiled = passesCompiled
        self.issues = issues
        self.notes = notes
    }

    /// True when no layer can draw: the picture would be the clear colour only.
    public var producedNothing: Bool { layersBuilt == 0 || passesCompiled == 0 }

    /// Sorts one line of `SceneRenderer.diagnostics` into an issue or a note.
    ///
    /// The lines are produced inside this package (SceneRenderer.swift, ImageLayer.swift,
    /// ParticleLayer.swift), so the wording is known. A line that matches nothing is reported as an
    /// issue of kind `other`: an unknown diagnostic is never hidden.
    public static func classify(_ line: String) -> (issue: Issue?, note: String?) {
        var message = Substring(line)
        var objectID: Int?
        var prefix = ""
        if message.hasPrefix("["), let close = message.firstIndex(of: "]") {
            let tag = message[message.index(after: message.startIndex)..<close]
            objectID = Int(tag)
            if objectID == nil { prefix = String(tag) + ": " }
            message = message[message.index(after: close)...].drop { $0 == " " }
        }
        var text = String(message)
        if text.hasPrefix("background ") { text.removeFirst("background ".count) }

        let informational = ["built ", "rope trimmed", "user texture "]
        if informational.contains(where: { text.hasPrefix($0) }) { return (nil, line) }

        let table: [(String, Kind)] = [
            ("model not found", .model),
            ("font material not found", .text),
            ("font background material not found", .text),
            ("particle material not found", .particle),
            ("effect material not found", .effect),
            ("material not found", .material),
            ("shader not found", .shader),
            ("shader ", .shader),
            ("texture unavailable", .texture),
            ("texture not found", .texture),
            ("texture could not be decoded", .texture),
            ("model not drawn", .model),
            ("effect not found", .effect),
            ("skipping effect pass", .effect),
            ("particle system", .particle),
            ("child system not found", .particle),
            ("unsupported particle", .particle),
            ("puppet", .puppet),
            ("could not allocate layer composites", .target),
            ("render target not found", .target),
            ("bloom:", .effect),
            ("scripts:", .script),
            ("pipeline", .pipeline),
        ]
        let kind = table.first(where: { text.hasPrefix($0.0) })?.1 ?? .other
        return (Issue(kind: kind, objectID: objectID, message: prefix + String(message)), nil)
    }
}
