import Foundation
import SceneHostKit
import SceneHostWMSupport
import Testing

/// The real content, when it is on this Mac: `content/real/library`, the development copy of the
/// library with Wallpaper Engine's base installation and what the owner downloaded (git-ignored;
/// docs/02-architecture.md, increment 5). These tests walk it and are skipped without it. They
/// read it and draw it; nothing of it is copied, written or kept, and no file of it is named here
/// beyond the layout of a library (`base/assets`, `base/projects/defaultprojects`, `items`).
///
/// What they hold for every scene, whatever it is called: it is recognised as a scene by the
/// rule of increment 5, the host answers its load (a picture or a reason), a scene whose load
/// is reported as a success shows more than one flat colour, and a colour that one of its
/// layer, model or particle materials hands to a property of the project changes the picture
/// when the property changes while the scene runs.
@Suite(.serialized) struct RealLibraryTests {
    static let library = WMSupport.packageDirectory.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("content/real/library", isDirectory: true)
    static let assets = library.appendingPathComponent("base/assets", isDirectory: true)
    static let present = FileManager.default.fileExists(atPath: assets.appendingPathComponent("shaders").path)
    static let missing: Comment = "content/real/library is not on this Mac"

    struct Item: Sendable {
        var folder: URL
        var project: JSONValue
        var name: String { folder.lastPathComponent }
    }

    /// Every item folder of the library: the stock wallpapers, then the imported items.
    static func items() -> [Item] {
        var folders: [URL] = []
        for parent in ["base/projects/defaultprojects", "items"] {
            let url = library.appendingPathComponent(parent, isDirectory: true)
            let found = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            folders += found.filter { $0.hasDirectoryPath && !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.path < $1.path }
        }
        return folders.compactMap { folder in
            guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent("project.json").path),
                  let project = LenientJSON.parse(data), case .object = project else { return nil }
            return Item(folder: folder, project: project)
        }
    }

    static func isScene(_ item: Item) -> Bool {
        SceneKindRule.decide(type: item.project["type"].stringValue, file: item.project["file"].stringValue,
                             dependency: SceneKindRule.namesDependency(item.project["dependency"])) == .scene
    }

    static func parameters(_ item: Item, in session: WMSession) -> LoadParameters {
        LoadParameters(item: item.folder.path, assets: assets.path, width: 640, height: 360, fps: 30,
                       properties: [:], cacheDirectory: session.cache.path, storageDirectory: session.storage.path, muted: true)
    }

    /// A grid of points over a 640x360 picture.
    static let grid: [(Int, Int)] = (0..<14).flatMap { row in (0..<24).map { column in (13 + column * 26, 12 + row * 25) } }

    /// How many points differ by more than `threshold` levels in some channel.
    static func pointsThatDiffer(_ one: SceneSample, _ other: SceneSample, by threshold: Int = 30) -> Int {
        zip(one.pixels, other.pixels).filter { a, b in
            max(abs(Int(a.red) - Int(b.red)), abs(Int(a.green) - Int(b.green)), abs(Int(a.blue) - Int(b.blue))) > threshold
        }.count
    }

    /// One flat colour all over (within 2 levels): the picture of a scene that draws nothing.
    static func isBlank(_ sample: SceneSample) -> Bool {
        guard let first = sample.pixels.first else { return true }
        return sample.pixels.allSatisfy { $0.isClose(to: first, tolerance: 2) }
    }

    static func mean(_ sample: SceneSample) -> [Double] {
        var sums = [0.0, 0.0, 0.0]
        for pixel in sample.pixels {
            sums[0] += Double(pixel.red); sums[1] += Double(pixel.green); sums[2] += Double(pixel.blue)
        }
        return sums.map { $0 / Double(max(1, sample.pixels.count)) }
    }

    static func largestDifference(_ one: [Double], _ other: [Double]) -> Double {
        zip(one, other).map { abs($0 - $1) }.max() ?? 0
    }

    // MARK: Documents

    @Test(.enabled(if: RealLibraryTests.present, RealLibraryTests.missing))
    func everyJSONDocumentOfTheRealLibraryIsReadable() throws {
        // Strict JSON, or JSON with comments and trailing commas: the reading of increment 5.
        var count = 0, loose = 0
        var unreadable: [String] = []
        let walker = try #require(FileManager.default.enumerator(at: Self.library, includingPropertiesForKeys: nil))
        for case let file as URL in walker where file.pathExtension.lowercased() == "json" {
            guard let data = FileManager.default.contents(atPath: file.path) else { continue }
            count += 1
            if JSONValue.parse(data) != nil { continue }
            loose += 1
            if LenientJSON.parse(data) == nil { unreadable.append(file.path.replacingOccurrences(of: Self.library.path + "/", with: "")) }
        }
        #expect(count > 0)
        #expect(unreadable.isEmpty, "\(unreadable.count) of \(count) documents (\(loose) of them not strict JSON) cannot be read: \(unreadable.prefix(10))")
    }

    // MARK: Loads

    @Test(.enabled(if: RealLibraryTests.present, RealLibraryTests.missing), .timeLimit(.minutes(10)))
    func everySceneOfTheRealLibraryGetsAnAnswer() async throws {
        let items = Self.items()
        let scenes = items.filter(Self.isScene)
        #expect(!scenes.isEmpty, "the library holds \(items.count) items and none is a scene")
        // A project without a type is among the scenes when its file is a scene file.
        let typeless = scenes.filter { $0.project["type"].stringValue == nil }
        for item in typeless {
            #expect(SceneKindRule.sceneExtensions.contains(SceneKindRule.payloadExtension(item.project["file"].stringValue ?? "") ?? ""), "\(item.name)")
        }
        var drawn = 0
        for item in scenes {
            // A host of its own for every scene: one that brings its host down does not hide the next.
            try await withWMHost { session in
                do {
                    let loaded = try await session.client.load(Self.parameters(item, in: session))
                    #expect(loaded.ok, "\(item.name)")
                    #expect((loaded.layersBuilt ?? 0) >= 1, "\(item.name): a load that built nothing must not be reported as a success")
                    #expect(loaded.properties.map(\.name).sorted()
                                == (try ProjectFile.read(item: item.folder.path)).properties.map(\.name).sorted(), "\(item.name)")
                    drawn += 1
                } catch SceneHostClientError.loadFailed(let event) {
                    let reason = event.error ?? ""
                    #expect(!reason.isEmpty, "\(item.name): a failed load says why")
                    #expect(!reason.contains("not a scene item"), "\(item.name) is a scene by the rule and was refused for its kind: \(reason)")
                    #expect(!reason.contains("project.json cannot be read"), "\(item.name): \(reason)")
                }
                #expect(session.recorder.exit == nil, "\(item.name): the host ended: \(String(describing: session.recorder.exit)); \(session.recorder.errors)")
            }
        }
        #expect(drawn >= 1, "none of the \(scenes.count) scenes loaded")
    }

    /// "A scene that loads ok and shows one flat colour is reported as playing today. That is
    /// the worst outcome for the owner: a black desktop that claims to work." (the contract of
    /// increment 5). On the first real content three scenes did that; none may.
    @Test(.enabled(if: RealLibraryTests.present, RealLibraryTests.missing), .timeLimit(.minutes(10)))
    func noSceneOfTheRealLibraryThatLoadsShowsOneFlatColour() async throws {
        var looked = 0
        var flat: [String] = []
        for item in Self.items().filter(Self.isScene) {
            try await withWMHost(points: Self.grid) { session in
                do {
                    _ = try await session.client.load(Self.parameters(item, in: session))
                } catch SceneHostClientError.loadFailed {
                    return   // a failed load says so; that is honest
                }
                // Three looks, a second apart: a scene may start dark and must not stay flat.
                var blank = true
                for _ in 0..<3 where blank {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    if let sample = session.recorder.samples.last { blank = Self.isBlank(sample) }
                }
                looked += 1
                if blank { flat.append(item.name) }
            }
        }
        #expect(looked >= 1)
        #expect(flat.isEmpty, "\(flat.count) of \(looked) scenes load as a success and show one flat colour: \(flat)")
    }

    // MARK: Properties

    /// The material files a model file names: every zero-terminated text in it that is a path
    /// of a material (the names stand at the head of each mesh, whatever the version).
    static func materials(ofModel data: Data) -> [String] {
        var found: [String] = []
        var current: [UInt8] = []
        for byte in data {
            if byte == 0 {
                if current.count > 15, let text = String(bytes: current, encoding: .utf8), text.hasPrefix("materials/"), text.hasSuffix(".json") {
                    found.append(text)
                }
                current = []
            } else if byte >= 0x20 && byte < 0x7f {
                current.append(byte)
            } else {
                current = []
            }
        }
        return found
    }

    /// The colour properties that a material of one of the scene's image layers, models or
    /// particle systems hands to its shader (`usershadervalues`), read from the item's own
    /// loose files.
    static func boundColours(of item: Item) -> [String: String] {
        func document(_ relative: String) -> JSONValue? {
            for root in [item.folder, assets] {
                if let data = FileManager.default.contents(atPath: root.appendingPathComponent(relative).path), let value = LenientJSON.parse(data) {
                    return value
                }
            }
            return nil
        }
        guard let file = item.project["file"].stringValue, let scene = document(file) else { return [:] }
        var materials: [String] = []
        for object in scene["objects"].arrayValue ?? [] {
            if object["visible"].boolValue == false { continue }
            if let image = object["image"].stringValue, let model = document(image), let material = model["material"].stringValue {
                materials.append(material)
            }
            if let particle = object["particle"].stringValue, let system = document(particle), let material = system["material"].stringValue {
                materials.append(material)
            }
            if let model = object["model"].stringValue {
                for root in [item.folder, assets] {
                    if let data = FileManager.default.contents(atPath: root.appendingPathComponent(model).path) {
                        materials += Self.materials(ofModel: data)
                        break
                    }
                }
            }
        }
        var declared: [String: String] = [:]
        for (name, member) in item.project["general"]["properties"].objectValue ?? [:] {
            if member["type"].stringValue?.lowercased() == "color", let value = member["value"].stringValue { declared[name] = value }
        }
        var bound: [String: String] = [:]
        for material in materials {
            for pass in document(material)?["passes"].arrayValue ?? [] {
                for name in (pass["usershadervalues"].objectValue ?? [:]).keys {
                    if let value = declared[name] { bound[name] = value }
                }
            }
        }
        return bound
    }

    /// "r g b" turned into its complement.
    static func complement(_ colour: String) -> String {
        let parts = colour.split(separator: " ").compactMap { Double($0) }
        guard parts.count >= 3 else { return "0 0 1" }
        return parts.prefix(3).map { String(format: "%.3f", 1 - min(1, max(0, $0))) }.joined(separator: " ")
    }

    @Test(.enabled(if: RealLibraryTests.present, RealLibraryTests.missing), .timeLimit(.minutes(10)))
    func aColourAMaterialHandsToAPropertyChangesThePictureWhileTheSceneRuns() async throws {
        let candidates = Self.items().filter(Self.isScene).map { ($0, Self.boundColours(of: $0)) }.filter { !$0.1.isEmpty }
        #expect(!candidates.isEmpty, "no scene of the library binds a colour through usershadervalues on a layer, a model or a particle system")
        var checked = 0
        var blank: [String] = []
        for (item, colours) in candidates {
            try await withWMHost(points: Self.grid) { session in
                do {
                    _ = try await session.client.load(Self.parameters(item, in: session))
                } catch SceneHostClientError.loadFailed {
                    return   // the load itself is the business of `everySceneOfTheRealLibraryGetsAnAnswer`
                }
                let recorder = session.recorder
                // Two looks a second apart at the scene as it is: how much it moves by itself.
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let first = try #require(recorder.samples.last, "\(item.name): no frame")
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let second = try #require(recorder.samples.last)
                // A scene that loads and shows one flat colour draws nothing yet: there is no
                // picture a colour could change (the agent's picture check names such a scene).
                if Self.isBlank(second) { blank.append(item.name); return }
                let noise = Self.largestDifference(Self.mean(first), Self.mean(second))
                let pointNoise = Self.pointsThatDiffer(first, second)

                var change: [String: JSONValue] = [:]
                for (name, value) in colours { change[name] = .string(Self.complement(value)) }
                let reload = try await session.client.setProperties(change)
                #expect(reload.isEmpty, "\(item.name): a colour of a shader needs no load, but the host names \(reload)")
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let third = try #require(recorder.samples.last)
                #expect(third.number > second.number || noise == 0, "\(item.name): the scene went on")
                // Either the picture as a whole changed its colour, or a part of it did (a
                // coloured band on a background that stays): more than the scene moves by itself.
                let changed = Self.largestDifference(Self.mean(second), Self.mean(third))
                let points = Self.pointsThatDiffer(second, third)
                #expect((changed >= 5 && changed > 2 * noise) || (points >= 4 && points > 2 * pointNoise),
                        """
                        \(item.name): \(colours.keys.sorted()) turned into their complements moved the mean colour by \(changed) of 255 \
                        (it moves by \(noise) by itself) and changed \(points) of \(Self.grid.count) points (\(pointNoise) change by themselves)
                        """)
                #expect(recorder.exit == nil, "\(item.name): the host ended")
                checked += 1
            }
        }
        #expect(checked >= 1, "none of the \(candidates.count) scenes with bound colours loaded with a picture (blank: \(blank))")
        #expect(blank.isEmpty, "scenes that loaded and showed one flat colour: \(blank)")
    }
}
