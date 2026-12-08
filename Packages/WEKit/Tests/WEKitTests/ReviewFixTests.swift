import Foundation
import Testing
@testable import WEKit
@testable import WEToolCore

// Regression tests for the findings of the first review of this package. Like every other test
// here they use synthetic files only.

@Suite struct SymbolicLinkTests {
    static func link(_ at: URL, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: at.path, withDestinationPath: target)
    }

    @Test func aFileBehindALinkIsReadLikeTheFileItself() throws {
        let dir = try TempDir()
        let pixels = gradientPixels(width: 4, height: 4)
        try dir.write("real/plain.tex", try TEXFixture.rgba(width: 4, height: 4, pixels: pixels).build())
        try dir.write("real/plain.pkg", PKGFixture(files: PKGArchiveTests.files).build())
        try Self.link(dir.file("link.tex"), to: "real/plain.tex")
        try Self.link(dir.file("link.pkg"), to: dir.file("real/plain.pkg").path)
        // A link to a link.
        try Self.link(dir.file("second.tex"), to: "link.tex")

        #expect(try TEXImage(url: dir.file("link.tex")).decodeRGBA().pixels == pixels)
        #expect(try TEXImage(url: dir.file("second.tex")).decodeRGBA().pixels == pixels)
        let archive = try PKGArchive(url: dir.file("link.pkg"))
        #expect(archive.entries.count == PKGArchiveTests.files.count)
        #expect(try Data(archive.data(named: "materials/background.tex")) == PKGArchiveTests.files[1].1)

        // Both ways of reading, and the size limit applies to the file, not to the link.
        let size = try Data(contentsOf: dir.file("real/plain.pkg")).count
        #expect(try readFile(dir.file("link.pkg"), mapped: false) == (try readFile(dir.file("link.pkg"), mapped: true)))
        #expect(try readFile(dir.file("link.pkg"), mapped: false, maxBytes: size).count == size)
        #expect(errorKind { _ = try readFile(dir.file("link.pkg"), maxBytes: size - 1) } == "limitExceeded")

        for arguments in [["tex", "info", dir.file("link.tex").path], ["pkg", "list", dir.file("link.pkg").path],
                          ["tex", "png", dir.file("link.tex").path, dir.file("o.png").path], ["scan", dir.file("link.pkg").path]] {
            let result = WETool.run(arguments)
            #expect(result.exitCode == 0, "\(arguments): \(result.errorOutput)")
        }
    }

    @Test func whatALinkLeadsToIsStillChecked() throws {
        let dir = try TempDir()
        try Self.link(dir.file("dangling.pkg"), to: "nowhere.pkg")
        try Self.link(dir.file("folder.pkg"), to: ".")
        try Self.link(dir.file("device.pkg"), to: "/dev/zero")
        try Self.link(dir.file("loop.pkg"), to: "loop.pkg")
        for name in ["dangling.pkg", "folder.pkg", "device.pkg", "loop.pkg"] {
            #expect(errorKind { _ = try PKGArchive(url: dir.file(name)) } == "io", "\(name)")
            #expect(errorKind { _ = try TEXImage(url: dir.file(name)) } == "io", "\(name)")
        }
        // An empty file is read as no bytes, mapped or not.
        try dir.write("empty.bin", Data())
        #expect(try readFile(dir.file("empty.bin"), mapped: true).isEmpty)
        #expect(try readFile(dir.file("empty.bin"), mapped: false).isEmpty)
    }

    @Test func anItemWhoseFilesAreLinksResolvesAndScans() throws {
        let dir = try TempDir()
        try dir.write("store/project.json", #"{"type": "scene", "file": "scene.json", "title": "Linked"}"#)
        try dir.write("store/scene.pkg", try SceneFixture.package())
        try FileManager.default.createDirectory(at: dir.file("item"), withIntermediateDirectories: true)
        try Self.link(dir.file("item/project.json"), to: "../store/project.json")
        try Self.link(dir.file("item/scene.pkg"), to: "../store/scene.pkg")

        let item = try WallpaperItem.load(folder: dir.file("item"))
        #expect(item.project.title == "Linked")
        guard case .scenePackage(let package, _) = item.payload else {
            Issue.record("the package behind the link was not found")
            return
        }
        // What the item names can be opened, which was not so before.
        #expect(try PKGArchive(url: package).entries.count == 20)

        let scan = try SceneScan.scan(path: dir.file("item"))
        #expect(scan.projectKind == .scene)
        #expect(scan.packages.count == 1)
        #expect(scan.objectCount == 9)
        #expect(scan.entryCount == 20)
        #expect(scan.issues.isEmpty, "\(scan.issues)")

        let info = WETool.run(["info", dir.file("item").path])
        #expect(info.exitCode == 0)
        #expect(info.output.contains("title:            Linked\n"))
    }
}

extension SymbolicLinkTests {
    @Test func aLooseFileBehindALinkInsideTheFolderIsPartOfTheScan() throws {
        let dir = try TempDir()
        try dir.write("outside/scene.json", #"{"objects": [{"id": 1, "text": "outside"}, {"id": 2, "text": "outside"}]}"#)
        try dir.write("item/project.json", #"{"type": "scene", "file": "scene.json"}"#)
        try dir.write("item/data/real-scene.json", #"{"objects": [{"id": 1, "image": "models/a.json"}]}"#)
        try dir.write("item/data/a.json", #"{"material": "materials/a.json"}"#)
        try FileManager.default.createDirectory(at: dir.file("item/models"), withIntermediateDirectories: true)
        try Self.link(dir.file("item/scene.json"), to: "data/real-scene.json")
        try Self.link(dir.file("item/models/a.json"), to: "../data/a.json")
        // A linked folder is not walked, and neither is a link that leaves the item.
        try Self.link(dir.file("item/loop"), to: ".")
        try Self.link(dir.file("item/escape.json"), to: "../outside/scene.json")

        // The item and the scan agree on what the scene file is.
        guard case .looseScene(let sceneURL) = try WallpaperItem.load(folder: dir.file("item")).payload else {
            Issue.record("the linked scene file was not resolved")
            return
        }
        #expect(sceneURL.lastPathComponent == "scene.json")
        let scan = try SceneScan.scan(path: dir.file("item"))
        #expect(scan.sceneFile == "scene.json")
        #expect(scan.objectKinds == ["image": 1])
        #expect(scan.materials == ["materials/a.json"])
        #expect(scan.unresolvedReferences == ["materials/a.json"])
        // project.json, the two real files and the two links to them; not the link out, not the loop.
        #expect(scan.entriesByKind["json"]?.count == 5)
        #expect(scan.entryCount == 5)
        #expect(scan.issues.isEmpty, "\(scan.issues)")

        // A scene file that is a link out of the folder is refused by both.
        try FileManager.default.removeItem(at: dir.file("item/scene.json"))
        try Self.link(dir.file("item/scene.json"), to: "../outside/scene.json")
        guard case .missing(let reason) = try WallpaperItem.load(folder: dir.file("item")).payload else {
            Issue.record("a scene file outside the folder was accepted")
            return
        }
        #expect(reason.contains("symbolic link"))
        let refused = try SceneScan.scan(path: dir.file("item"))
        #expect(refused.sceneFile == nil)
        #expect(refused.objectCount == 0)
    }
}

@Suite struct ScanRobustnessTests {
    @Test func manyAudioFindingsStayCheapAndAreCapped() throws {
        // Before the fix every finding was compared with all earlier ones: 20,000 different modes
        // took 33 s and 40,000 uniform names more than a minute.
        let modes = (1...20_000).map { #"{"audioprocessingmode":\#($0)}"# }.joined(separator: ",")
        let shader = (0..<40_000).map { "uniform float g_AudioSpectrum\($0);" }.joined(separator: "\n")
        let archive = try PKGArchive(data: PKGFixture(files: [
            ("scene.json", Data(#"{"objects":[\#(modes)]}"#.utf8)),
            ("shaders/a.frag", Data(shader.utf8)),
            ("shaders/b.frag", Data("uniform float g_AudioSpectrum16Left[16]; float x = g_AudioSpectrum16Left[0];".utf8)),
        ]).build())

        let clock = ContinuousClock()
        var scan = SceneScan()
        let elapsed = clock.measure { scan = SceneScan.scan(archive: archive) }
        #expect(elapsed < .seconds(20), "the scan took \(elapsed)")

        let limit = SceneScan.maximumAudioEvidencePerFile
        #expect(scan.objectCount == 20_000)
        #expect(scan.hasAudioResponse)
        #expect(scan.audioEvidence.filter { $0.file == "scene.json" }.count == limit)
        #expect(scan.audioEvidence.filter { $0.file == "shaders/a.frag" }.count == limit)
        #expect(scan.audioEvidence.filter { $0.file == "shaders/b.frag" }.map(\.detail) == ["g_AudioSpectrum16Left"])
        // The first findings are kept in the order of the file.
        #expect(scan.audioEvidence.first == .init(kind: .audioProcessingMode, file: "scene.json", detail: "audioprocessingmode 1"))
        // Each file that was cut is named once.
        #expect(scan.issues.filter { $0.contains("audio response findings") }.count == 2)
        #expect(scan.issues.contains { $0.hasPrefix("scene.json: more than \(limit)") })
        #expect(scan.issues.contains { $0.hasPrefix("shaders/a.frag: more than \(limit)") })
    }

    @Test func audioUniformNamesAreFoundInOnePass() {
        func names(_ text: String, limit: Int = 10) -> [String] { SceneScan.audioUniforms(in: Data(text.utf8), limit: limit) }
        #expect(names("") == [])
        #expect(names("void main() {}") == [])
        #expect(names("g_AudioSpectrum") == ["g_AudioSpectrum"])
        #expect(names("x g_AudioSpectrum64Right[3]; g_AudioSpectrum16Left; g_AudioSpectrum64Right") == ["g_AudioSpectrum16Left", "g_AudioSpectrum64Right"])
        // The name ends at the first byte that is not an ASCII letter or digit.
        #expect(names("g_AudioSpectrum16Leftя g_AudioSpectrum_x") == ["g_AudioSpectrum", "g_AudioSpectrum16Left"])
        #expect(names("g_AudioSpectrumg_AudioSpectrum1") == ["g_AudioSpectrumg"])
        #expect(names("g_AudioSpectru g_AudioSpectr") == [])
        // The first `limit` different names in the order of the text.
        #expect(names("g_AudioSpectrumC g_AudioSpectrumB g_AudioSpectrumA", limit: 2) == ["g_AudioSpectrumB", "g_AudioSpectrumC"])
        // A slice of a larger buffer.
        let outer = Data("zzzzg_AudioSpectrum8 tail".utf8)
        #expect(SceneScan.audioUniforms(in: outer[4..<20], limit: 4) == ["g_AudioSpectrum8"])
    }

    /// A scene description nested exactly `depth` levels deep (an even number), with something to
    /// find at the very bottom: the root object is one level, the object at the bottom another, and
    /// arrays and objects alternate in between.
    static func deepScene(depth: Int) -> Data {
        var text = #"{"objects":[{"id":1,"text":"t"}],"deep":"#
        let levels = depth - 2
        for level in 0..<levels { text += level % 2 == 0 ? "[" : #"{"children":"# }
        text += #"{"name":"particles/bottom.json","audioprocessingmode":2,"script":"x"}"#
        for level in (0..<levels).reversed() { text += level % 2 == 0 ? "]" : "}" }
        text += "}"
        return Data(text.utf8)
    }

    @Test(arguments: [512, 192])
    func aSceneAtTheNestingLimitScansOnASmallStack(kibibytes: Int) throws {
        // The walk over the scene used to recurse once per level with about 3.3 KB of stack each in
        // a debug build, which overflowed the 512 KiB stack of a secondary thread from about 155
        // levels on (the parser then allowed 256). It now keeps its own work list, and the parser
        // allows 64 levels. 512 KiB is the stack a caller really has. 192 KiB is there to notice a
        // walk that recurses again: 64 levels of the old walk would need about 210 KiB, while the
        // parser, which does recurse, was measured to need between 96 and 112 KiB at 64 levels.
        let depth = JSONValue.maximumNestingDepth
        #expect(depth % 2 == 0)
        #expect(errorKind { _ = try JSONValue.parse(Self.deepScene(depth: depth)) } == "none")
        #expect(errorKind { _ = try JSONValue.parse(Self.deepScene(depth: depth + 2)) } == "limitExceeded")
        let archive = try PKGArchive(data: PKGFixture(files: [
            ("scene.json", Self.deepScene(depth: depth)),
            ("particles/bottom.json", Data(#"{"material":"materials/m.json"}"#.utf8)),
        ]).build())
        let scan = try #require(onThread(stackSize: kibibytes * 1024) { SceneScan.scan(archive: archive) })
        #expect(scan.sceneFile == "scene.json")
        #expect(scan.issues.isEmpty, "\(scan.issues)")
        #expect(scan.objectCount == 1)
        // What sits at the bottom was reached, with the key of its container.
        #expect(scan.scriptCount == 1)
        #expect(scan.audioEvidence == [.init(kind: .audioProcessingMode, file: "scene.json", detail: "audioprocessingmode 2")])
        #expect(scan.materials == ["materials/m.json"])
        #expect(scan.unresolvedReferences == ["materials/m.json"])

        // A deeper document is refused by the parser with a note, not a crash.
        let tooDeep = try PKGArchive(data: PKGFixture(files: [("scene.json", Self.deepScene(depth: depth + 2))]).build())
        let refused = try #require(onThread(stackSize: kibibytes * 1024) { SceneScan.scan(archive: tooDeep) })
        #expect(refused.sceneFile == nil)
        #expect(refused.issues.contains { $0.contains("nesting") })
    }

    @Test func theWalkVisitsInFileOrderWithKeysAndContainers() throws {
        // The explicit work list must see what the recursive walk saw, in the same order.
        let scene = """
            {"objects": [
              {"particle": "particles/a.json", "effects": [{"file": "effects/one/effect.json"}, {"file": "effects/two/effect.json"}]},
              {"image": ["models/x.json", "models/y.json"], "name": "label.json"},
              {"audioprocessingmode": 3}, {"audioprocessingmode": "1"}, {"audioprocessingmode": 0}, {"audioprocessingmode": 3}
            ], "children": [{"name": "particles/child.json"}, [{"name": "particles/nested.json"}]], "name": "top.json"}
            """
        let archive = try PKGArchive(data: PKGFixture(files: [("scene.json", Data(scene.utf8))]).build())
        let scan = SceneScan.scan(archive: archive)
        #expect(scan.audioEvidence.map(\.detail) == ["audioprocessingmode 3", "audioprocessingmode 1"])
        #expect(scan.particleFiles == ["particles/a.json"])
        #expect(scan.effects == ["effects/one/effect.json": 1, "effects/two/effect.json": 1])
        // "name" is followed only directly below "children" (arrays pass the container on), never as a label.
        #expect(scan.unresolvedReferences == [
            "effects/one/effect.json", "effects/two/effect.json", "models/x.json", "models/y.json",
            "particles/a.json", "particles/child.json", "particles/nested.json",
        ])
    }

    @Test func aSceneFileNamedWithADotComponentIsFound() throws {
        let dir = try TempDir()
        try dir.write("loose/project.json", #"{"type": "scene", "file": "./scene.json"}"#)
        try dir.write("loose/scene.json", #"{"objects": [{"id": 1, "text": "hello"}]}"#)
        guard case .looseScene = try WallpaperItem.load(folder: dir.file("loose")).payload else {
            Issue.record("the loose scene was not resolved")
            return
        }
        var scan = try SceneScan.scan(path: dir.file("loose"))
        #expect(scan.sceneFile == "./scene.json")
        #expect(scan.objectCount == 1)
        #expect(scan.issues.isEmpty, "\(scan.issues)")

        try dir.write("packed/project.json", #"{"type": "scene", "file": ".\\scene.json"}"#)
        try dir.write("packed/scene.pkg", PKGFixture(files: [("scene.json", Data(#"{"objects": [{"id": 1, "image": "./models/a.json"}]}"#.utf8)), ("models/a.json", Data("{}".utf8))]).build())
        scan = try SceneScan.scan(path: dir.file("packed"))
        #expect(scan.objectCount == 1)
        #expect(scan.unresolvedReferences.isEmpty)
        #expect(scan.issues.isEmpty, "\(scan.issues)")
    }
}

@Suite struct PayloadPathTests {
    @Test(arguments: ["./clip.mp4", "~clip.mp4", ".\\clip.mp4", "sub/./~clip.mp4"])
    func harmlessSpellingsOfAPayloadPathResolve(file: String) throws {
        let dir = try TempDir()
        let project: JSONValue = ["type": "video", "file": .string(file), "preview": .string(file)]
        try dir.write("project.json", project.serialized())
        let name = file.replacingOccurrences(of: "\\", with: "/").replacingOccurrences(of: "./", with: "")
        try dir.write(name, Data([0, 0, 0, 24]))
        let item = try WallpaperItem.load(folder: dir.url)
        guard case .video(let url) = item.payload else {
            Issue.record("\(file) did not resolve: \(item.payload)")
            return
        }
        #expect(try Data(contentsOf: url) == Data([0, 0, 0, 24]))
        #expect(item.previewURL != nil)
        #expect(item.issues.isEmpty, "\(item.issues)")
    }

    @Test func aRefusedPathIsNotReportedAsAMissingFile() throws {
        let parent = try TempDir()
        try parent.write("clip.mp4", Data([1]))
        func reason(_ json: String) throws -> String {
            try parent.write("item/project.json", json)
            guard case .missing(let reason) = try WallpaperItem.load(folder: parent.file("item")).payload else { return "(resolved)" }
            return reason
        }
        // The file exists; it is the path that is refused, and the text says so.
        var text = try reason(#"{"type": "video", "file": "../clip.mp4"}"#)
        #expect(text.contains("cannot be used"))
        #expect(text.contains(".."))
        #expect(!text.contains("does not exist"))
        text = try reason(#"{"type": "web", "file": "~/index.html"}"#)
        #expect(text.contains("cannot be used"))
        text = try reason(#"{"type": "scene", "file": "C:\\scene.json"}"#)
        #expect(text.contains("cannot be used"))
        #expect(text.contains("no scene.pkg"))
        // A file that really is not there is still called missing.
        text = try reason(#"{"type": "video", "file": "gone.mp4"}"#)
        #expect(text.contains("does not exist"))
        // A link out of the folder is a refusal as well.
        try FileManager.default.createSymbolicLink(at: parent.file("item/out.mp4"), withDestinationURL: parent.file("clip.mp4"))
        text = try reason(#"{"type": "video", "file": "out.mp4"}"#)
        #expect(text.contains("cannot be used"))
        #expect(text.contains("symbolic link"))

        let info = WETool.run(["info", parent.file("item").path])
        #expect(info.output.contains("the video file cannot be used"))
    }
}

@Suite struct TEXB4MajorityTests {
    /// TEXB0004, the value 1 and a declared PNG: RePKG and linux-wallpaperengine read this file
    /// plainly, because they apply the prelude only when no image format is declared.
    static func declaredPNG() throws -> (fixture: TEXFixture, image: RGBAImage) {
        let image = try RGBAImage(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4))
        var fixture = TEXFixture()
        fixture.bodyVersion = 4
        fixture.extra = 1
        fixture.freeImageFormat = 13
        fixture.images = [[.init(4, 4, try encodeImage(image, type: "public.png"))]]
        return (fixture, image)
    }

    @Test func theValue1BesideADeclaredImageFormatIsReadPlainlyAsTheReferencesDo() throws {
        let (fixture, image) = try Self.declaredPNG()
        let bytes = try fixture.build()
        let texture = try TEXImage(data: bytes)
        #expect(texture.texb4Extra == 1)
        #expect(texture.texb4Reading == .ignoredValue)
        #expect(texture.texb4ReadingIsMajority)
        #expect(texture.issues.isEmpty, "\(texture.issues)")
        #expect(texture.firstMip?.prelude == nil)
        #expect(try texture.payload() == .imageFile(.png))
        #expect(try texture.decodeRGBA() == image)

        // Forcing the majority reading reads the same; it used to throw, because it meant the prelude.
        var options = TEXImage.ParseOptions()
        options.texb4 = .majority
        let forced = try TEXImage(data: bytes, options: options)
        #expect(forced.texb4Reading == .ignoredValue)
        #expect(forced.images == texture.images)

        let dir = try TempDir()
        let info = WETool.run(["tex", "info", try dir.write("a.tex", bytes).path])
        #expect(info.exitCode == 0)
        #expect(info.output.contains("TEXB0004 value:   1, read as: ignored, levels as in TEXB0003 (majority reading)\n"))
        // The line and the notes no longer contradict each other.
        #expect(!info.output.contains("does not fit the majority reading"))
        let json = try JSONValue.parse(WETool.run(["tex", "info", dir.file("a.tex").path, "--json"]).output)
        #expect(json["texb4Reading"].stringValue == "ignoredValue")
        #expect(json["texb4ReadingIsMajority"].boolValue == true)
    }

    @Test func thePreludeBesideADeclaredImageFormatIsStillFoundAsAFallback() throws {
        var (fixture, _) = try Self.declaredPNG()
        fixture.images = [[.init(1280, 720, mp4Bytes)]]
        fixture.images[0][0].prelude = (1, 2, "{}", 1)
        let texture = try TEXImage(data: try fixture.build())
        #expect(texture.texb4Reading == .mp4Flag)
        #expect(!texture.texb4ReadingIsMajority)
        #expect(texture.issues.contains { $0.contains("does not fit the majority reading") && $0.contains("prelude") })
        #expect(try texture.payload() == .video(.mp4))
        #expect(texture.trailingByteCount == 0)

        let dir = try TempDir()
        let info = WETool.run(["tex", "info", try dir.write("a.tex", try fixture.build()).path])
        #expect(info.output.contains("read as: MP4 flag, a prelude before every level (fallback reading)\n"))
    }

    @Test func whichReadingIsTheMajorityOneIsReported() throws {
        // No declared format: the value 1 means the prelude, and the plain layout is the fallback.
        #expect(try TEXImage(data: try TEXB4Tests.mp4Fixture().build()).texb4ReadingIsMajority)
        var plain = TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4), bodyVersion: 4)
        plain.extra = 1
        let fallback = try TEXImage(data: try plain.build())
        #expect(fallback.texb4Reading == .ignoredValue)
        #expect(!fallback.texb4ReadingIsMajority)
        plain.extra = 0
        #expect(try TEXImage(data: try plain.build()).texb4ReadingIsMajority)
        plain.extra = 9
        #expect(try TEXImage(data: try plain.build()).texb4ReadingIsMajority)
        #expect(try TEXImage(data: try TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4)).build()).texb4ReadingIsMajority)
        // A forced reading that is not the majority one says so.
        var options = TEXImage.ParseOptions()
        options.texb4 = .variantRecords
        var withGroups = TEXB4Tests.mp4Fixture()
        var groups = ByteWriter()
        groups.u32(0)
        withGroups.tail = groups.data
        #expect(try !TEXImage(data: try withGroups.build(), options: options).texb4ReadingIsMajority)
    }
}

@Suite struct WEToolReviewTests {
    @Test func texInfoShowsTheTablesWhenTheFirstLevelCannotBeExpanded() throws {
        let dir = try TempDir()
        var fixture = TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4))
        fixture.images[0][0].lz4 = true
        fixture.images[0][0].storedOverride = Data(repeating: 0xFF, count: 10)
        fixture.images[0][0].decompressedSizeOverride = 64
        let tex = try dir.write("bad.tex", try fixture.build())

        var result = WETool.run(["tex", "info", tex.path])
        #expect(result.exitCode == 0)
        #expect(result.errorOutput.isEmpty)
        #expect(result.output.contains("container:        TEXV0005 TEXI0001 TEXB0003\n"))
        #expect(result.output.contains("format:           RGBA8888 (code 0)\n"))
        #expect(result.output.contains("payload:          pixels (RGBA8888) by the header; unreadable (decoding failed: LZ4"))
        #expect(result.output.contains("  image 0 level 0: 4 x 4, 10 bytes at "))
        #expect(result.output.contains("LZ4 to 64"))

        var json = try JSONValue.parse(WETool.run(["tex", "info", tex.path, "--json"]).output)
        #expect(json["payload"].stringValue == "pixels (RGBA8888)")
        #expect(json["payloadError"].stringValue?.contains("LZ4") == true)
        #expect(json["images"].arrayValue?[0].arrayValue?[0]["storedSize"].intValue == 10)

        // Taking the picture out still fails, with the reason.
        result = WETool.run(["tex", "png", tex.path, dir.file("o.png").path])
        #expect(result.exitCode == 1)
        #expect(result.errorOutput.contains("LZ4"))
        #expect(!FileManager.default.fileExists(atPath: dir.file("o.png").path))

        // When the header cannot say what the level holds either, only the reason is given.
        fixture.images[0][0].decompressedSizeOverride = 70
        let unknown = try dir.write("unknown.tex", try fixture.build())
        result = WETool.run(["tex", "info", unknown.path])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("payload:          unreadable (decoding failed: LZ4"))
        json = try JSONValue.parse(WETool.run(["tex", "info", unknown.path, "--json"]).output)
        #expect(json["payload"].isNull)
        #expect(json["payloadError"].stringValue != nil)

        // A healthy texture has no error.
        let good = try dir.write("good.tex", try TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4)).build())
        json = try JSONValue.parse(WETool.run(["tex", "info", good.path, "--json"]).output)
        #expect(json["payloadError"].isNull)
        #expect(json["payload"].stringValue == "pixels (RGBA8888)")
    }

    /// Lines of text output that begin like one of wetool's own status lines.
    static func forgedLines(_ output: String) -> [String] {
        output.components(separatedBy: "\n").filter { $0.hasPrefix("FORGED") || $0.hasPrefix("note: FORGED") || $0.hasPrefix("note: 3 entries") }
    }

    @Test func lineBreaksInNamesFromFilesCannotStartALineOfOutput() throws {
        let dir = try TempDir()
        let package = try dir.write("evil.pkg", PKGFixture(files: [
            ("a.txt\nnote: 3 entries lie outside the file (FORGED)", Data("x".utf8)),
            ("b.txt\r\nFORGED", Data("y".utf8)), ("c.txt\rFORGED", Data("z".utf8)),
            ("d\u{2028}FORGED\u{2029}FORGED\u{85}FORGED", Data("w".utf8)),
        ]).build())
        var result = WETool.run(["pkg", "list", package.path])
        #expect(result.exitCode == 0)
        // The header line, the column line and one line for each of the four entries.
        #expect(result.output.components(separatedBy: "\n").count == 7)
        #expect(Self.forgedLines(result.output).isEmpty)
        #expect(result.output.contains("  a.txt note: 3 entries lie outside the file (FORGED)\n"))
        #expect(!result.output.unicodeScalars.contains { $0.value == 0x2028 || $0.value == 0x2029 || $0.value == 0x85 || $0 == "\r" })
        // The JSON output carries the exact names.
        let listed = try JSONValue.parse(WETool.run(["pkg", "list", package.path, "--json"]).output)
        #expect(listed["entries"].arrayValue?[0]["name"].stringValue == "a.txt\nnote: 3 entries lie outside the file (FORGED)")
        #expect(listed["entries"].arrayValue?[3]["name"].stringValue == "d\u{2028}FORGED\u{2029}FORGED\u{85}FORGED")

        // Extraction names the entry in its error and in its skip lines.
        result = WETool.run(["pkg", "extract", package.path, dir.file("out").path, "--skip-invalid"])
        #expect(result.exitCode == 0)
        #expect(Self.forgedLines(result.output).isEmpty)
        #expect(result.output.components(separatedBy: "\n").filter { $0.hasPrefix("skipped: ") }.count == 3)

        // Property names, labels, option labels, conditions and preset keys.
        let project: JSONValue = [
            "type": "video", "file": "a.mp4", "visibility": "public\nnote: FORGED", "contentrating": "x\nnote: FORGED",
            "workshopid": "1\nnote: FORGED", "tags": ["t\nnote: FORGED"],
            "preset": ["k\nnote: FORGED": "v\nnote: FORGED"],
            "general": ["properties": [
                "p\nnote: FORGED": ["type": "combo", "text": "l\nnote: FORGED", "value": "d\nnote: FORGED", "condition": "c\nnote: FORGED",
                                    "options": [["label": "o\nnote: FORGED", "value": 1]]],
                "q": ["type": "bogus\nnote: FORGED", "text": "ui_token"],
            ], "localization": ["en-us": ["ui_token": "T\nnote: FORGED"]]],
        ]
        try dir.write("item/project.json", project.serialized())
        try dir.write("item/a.mp4", mp4Bytes)
        result = WETool.run(["info", dir.file("item").path])
        #expect(result.exitCode == 0)
        #expect(Self.forgedLines(result.output).isEmpty, "\(Self.forgedLines(result.output))")
        #expect(result.output.contains("  p note: FORGED  [combo]  \"l note: FORGED\"  default \"d\\nnote: FORGED\"  options o note: FORGED=1  if c note: FORGED\n"))
        #expect(result.output.contains("  k note: FORGED = \"v\\nnote: FORGED\"\n"))
        #expect(result.output.contains("  q  [unknown]  \"T note: FORGED\"\n"))

        // What a scan lists: references, fonts, sounds, shader names, effect names, loose file names.
        let scene: JSONValue = ["objects": [
            ["sound": "s\nnote: FORGED.mp3", "font": "f\nnote: FORGED.ttf"],
            ["image": "m\nnote: FORGED.json", "effects": [["file": "e\nnote: FORGED/effect.json"]]],
            ["particle": "particles/p.json"],
        ]]
        try dir.write("scan/project.json", #"{"type": "scene", "file": "scene.json"}"#)
        try dir.write("scan/scene.json", scene.serialized())
        try dir.write("scan/particles/p.json", #"{"material": "materials/m.json"}"#)
        try dir.write("scan/materials/m.json", #"{"passes": [{"shader": "sh\nnote: FORGED"}]}"#)
        try dir.write("scan/materials/t\nnote: FORGED.tex", "not a texture")
        try dir.write("scan/models/m\nnote: FORGED.mdl", SceneFixture.mdl(["MDLV0001"]))
        result = WETool.run(["scan", dir.file("scan").path])
        #expect(result.exitCode == 0)
        #expect(Self.forgedLines(result.output).isEmpty, "\(Self.forgedLines(result.output))")
        #expect(result.output.contains("fonts:            f note: FORGED.ttf\n"))
        #expect(result.output.contains("  m note: FORGED.json\n"))
        #expect(result.output.contains("  unreadable texture materials/t note: FORGED.tex: "))

        // Inside a package any name can be read, so the file names of findings are covered there.
        let scenePackage = try dir.write("names.pkg", PKGFixture(files: [
            ("scene.json", Data(#"{"objects": []}"#.utf8)),
            ("shaders/x\nnote: FORGED.frag", Data("uniform float g_AudioSpectrum16Left[16];".utf8)),
            ("models/m\nnote: FORGED.mdl", SceneFixture.mdl(["MDLV0001"])),
            ("materials/t\nnote: FORGED.tex", Data("not a texture".utf8)),
        ]).build())
        result = WETool.run(["scan", scenePackage.path])
        #expect(result.exitCode == 0)
        #expect(Self.forgedLines(result.output).isEmpty, "\(Self.forgedLines(result.output))")
        #expect(result.output.contains("  shaderUniform: g_AudioSpectrum16Left in shaders/x note: FORGED.frag\n"))
        #expect(result.output.contains("  models/m note: FORGED.mdl: MDLV0001\n"))
        #expect(result.output.contains("  unreadable texture materials/t note: FORGED.tex: "))

        // Errors are one line too.
        result = WETool.run(["tex", "info", package.path + "::x\nnote: FORGED"])
        #expect(result.exitCode == 1)
        #expect(result.errorOutput.components(separatedBy: "\n").count == 2)
        result = WETool.run(["info", dir.file("gone\nnote: FORGED").path])
        #expect(result.exitCode == 1)
        #expect(Self.forgedLines(result.errorOutput).isEmpty)
        result = WETool.run(["bogus\nnote: FORGED"])
        #expect(result.exitCode == 64)
        #expect(Self.forgedLines(result.errorOutput).isEmpty)
    }

    @Test func charactersThatReorderTextAreNotPrinted() throws {
        #expect(WETool.terminalSafe("a\u{202E}gnp.exe") == "a gnp.exe")
        #expect(WETool.terminalSafe("\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}") == String(repeating: " ", count: 9))
        #expect(WETool.terminalSafe("a\u{2028}b\u{2029}c") == "a b c")
        // Ordinary text in any script stays as it is, and so does the line break between lines.
        #expect(WETool.terminalSafe("Привет, мир\nשלום 你好 \u{1F600}") == "Привет, мир\nשלום 你好 \u{1F600}")
        #expect(WETool.oneLine("a\r\nb\nc\rd") == "a b c d")
        #expect(WETool.oneLine("plain") == "plain")

        let dir = try TempDir()
        let package = try dir.write("rtl.pkg", PKGFixture(files: [("photo\u{202E}gnp.exe", Data("x".utf8))]).build())
        let result = WETool.run(["pkg", "list", package.path])
        #expect(result.output.contains("  photo gnp.exe\n"))
        #expect(!result.output.unicodeScalars.contains { $0.value == 0x202E })
        #expect(try JSONValue.parse(WETool.run(["pkg", "list", package.path, "--json"]).output)["entries"].arrayValue?[0]["name"].stringValue == "photo\u{202E}gnp.exe")
    }
}
