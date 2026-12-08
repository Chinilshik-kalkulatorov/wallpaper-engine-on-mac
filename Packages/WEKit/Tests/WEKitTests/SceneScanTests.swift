import Foundation
import Testing
@testable import WEKit

/// A synthetic scene package that uses every feature the scan reports.
enum SceneFixture {
    static let sceneJSON = """
        {
          "version": 2,
          "camera": {"center": "0 0 -1", "eye": "0 0 0", "up": "0 1 0"},
          "general": {"clearcolor": {"user": "schemecolor", "value": "0 0 0"}, "bloom": true},
          "objects": [
            {"id": 1, "name": "bg", "image": "models/bg.json", "origin": "960 540 0",
             "visible": {"user": "showbg", "value": true},
             "effects": [
               {"file": "effects/waterripple/effect.json",
                "passes": [{"textures": [null, "masks/mask1"],
                            "constantshadervalues": {"speed": {"script": "export function update(v) { return v; }", "value": 1}}}]},
               {"file": "effects/custom/effect.json"}
             ]},
            {"id": 2, "name": "puppet", "image": "models/girl.json", "animationlayers": [{"animation": 3}]},
            {"id": 3, "name": "rain", "particle": "particles/rain.json"},
            {"id": 4, "name": "music", "sound": ["sounds/loop.mp3"]},
            {"id": 5, "name": "clock", "font": "fonts/clock.ttf", "pointsize": 32,
             "text": {"script": "'use strict'; let buffers = engine.registerAudioBuffers(engine.AUDIO_RESOLUTION_16); export function update() { return ''; }", "value": "12:00"}},
            {"id": 6, "name": "lamp", "light": "point"},
            {"id": 7, "name": "statue", "model": "models/statue.mdl"},
            {"id": 8, "name": "notes.json"},
            {"id": 9, "image": "models/bg.json"}
          ]
        }
        """

    static func mdl(_ stamps: [String]) -> Data {
        var data = Data()
        for stamp in stamps {
            data.append(Data(stamp.utf8))
            data.append(0)
            data.append(Data((0..<40).map { UInt8(truncatingIfNeeded: $0 * 7 + 1) }))
        }
        return data
    }

    static func files() throws -> [(String, Data)] {
        func text(_ value: String) -> Data { Data(value.utf8) }
        var video = TEXFixture()
        video.flags = 32
        video.images = [[.init(640, 360, mp4Bytes)]]
        var sprite = TEXSpriteTests.fixture(stamp: "TEXS0003", frames: TEXSpriteTests.twoFrames)
        sprite.bodyVersion = 4
        sprite.format = 0
        return [
            ("scene.json", text(sceneJSON)),
            ("models/bg.json", text(#"{"material": "materials/bg.json", "width": 1920, "height": 1080}"#)),
            ("models/girl.json", text(#"{"material": "materials/girl.json", "puppet": "models/girl_puppet.mdl"}"#)),
            ("materials/bg.json", text(#"{"passes": [{"shader": "genericimage2", "textures": ["bg"]}]}"#)),
            ("materials/girl.json", text(#"{"passes": [{"shader": "genericimage2", "textures": ["girl", "_rt_FullFrameBuffer"], "combos": {"SKINNING": 1}}]}"#)),
            ("effects/custom/effect.json", text(#"{"name": "custom", "passes": [{"material": "materials/effects/custom.json", "bind": [{"name": "previous", "index": 0}]}], "dependencies": ["materials/util/helper.json"]}"#)),
            ("materials/effects/custom.json", text(#"{"passes": [{"shader": "effects/custom_bars"}]}"#)),
            ("shaders/effects/custom_bars.frag", text("uniform float g_AudioSpectrum16Left[16];\nuniform float g_AudioSpectrum16Right[16];\nvoid main() { gl_FragColor = vec4(g_AudioSpectrum16Left[0]); }\n")),
            ("shaders/effects/custom_bars.vert", text("void main() {}\n")),
            ("particles/rain.json", text(#"{"material": "materials/particle/drop.json", "emitter": [{"name": "boxrandom", "audioprocessingmode": 1}], "children": [{"name": "particles/splash.json"}]}"#)),
            ("particles/splash.json", text(#"{"material": "materials/particle/drop.json", "emitter": [{"audioprocessingmode": 0}]}"#)),
            ("materials/particle/drop.json", text(#"{"passes": [{"shader": "genericparticle", "textures": ["particle/drop"]}]}"#)),
            ("materials/bg.tex", try TEXFixture.rgba(width: 4, height: 4, pixels: gradientPixels(width: 4, height: 4)).build()),
            ("materials/girl.tex", try sprite.build()),
            ("materials/clip.tex", try video.build()),
            ("materials/broken.tex", Data("this is not a texture".utf8)),
            ("models/girl_puppet.mdl", mdl(["MDLV0023", "MDLS0004", "MDAT0001", "MDLA0005"])),
            ("models/statue.mdl", mdl(["MDLV0016"])),
            ("sounds/loop.mp3", Data([0xFF, 0xFB, 0x90, 0x00])),
            ("fonts/clock.ttf", Data([0, 1, 0, 0])),
        ]
    }

    static func package() throws -> Data {
        PKGFixture(version: "PKGV0021", files: try files()).build()
    }
}

@Suite struct SceneScanTests {
    @Test func summarisesAPackage() throws {
        let dir = try TempDir()
        let url = try dir.write("scene.pkg", try SceneFixture.package())
        let scan = try SceneScan.scan(path: url)

        #expect(scan.source == "scene.pkg")
        #expect(scan.projectKind == nil)
        #expect(scan.packages == [SceneScan.PackageInfo(name: "scene.pkg", version: "PKGV0021", entryCount: 20,
                                                         payloadBytes: try SceneFixture.files().reduce(0) { $0 + $1.1.count })])
        #expect(scan.entryCount == 20)
        #expect(scan.entriesByKind["json"]?.count == 10)
        #expect(scan.entriesByKind["texture"]?.count == 4)
        #expect(scan.entriesByKind["shader"]?.count == 2)
        #expect(scan.entriesByKind["model"]?.count == 2)
        #expect(scan.entriesByKind["audio"]?.count == 1)
        #expect(scan.entriesByKind["font"]?.count == 1)
        #expect(scan.entriesByKind["audio"]?.bytes == 4)

        #expect(scan.sceneFile == "scene.json")
        #expect(scan.sceneVersion == 2)
        #expect(scan.objectCount == 9)
        #expect(scan.objectKinds == ["image": 3, "particle": 1, "sound": 1, "text": 1, "light": 1, "model": 1, "group": 1])

        #expect(scan.effects == ["effects/waterripple/effect.json": 1, "effects/custom/effect.json": 1])
        #expect(scan.shaders == [
            SceneScan.ShaderUse(name: "effects/custom_bars", isInItem: true, wasInspected: true),
            SceneScan.ShaderUse(name: "genericimage2", isInItem: false, wasInspected: false),
            SceneScan.ShaderUse(name: "genericparticle", isInItem: false, wasInspected: false),
        ])
        #expect(scan.uninspectedShaderCount == 2)
        #expect(scan.materials == ["materials/bg.json", "materials/effects/custom.json", "materials/girl.json", "materials/particle/drop.json"])
        #expect(scan.particleFiles == ["particles/rain.json"])
        #expect(scan.soundFiles == ["sounds/loop.mp3"])
        #expect(scan.fonts == ["fonts/clock.ttf"])
        #expect(scan.renderTargets == ["_rt_FullFrameBuffer"])
        // Stock effects and their materials live in the shared assets tree, not in the item.
        #expect(scan.unresolvedReferences == ["effects/waterripple/effect.json", "materials/util/helper.json"])

        #expect(scan.scriptCount == 2)
        #expect(scan.userBindingCount == 2)
        #expect(scan.hasScripts)
        #expect(scan.hasParticles)
        #expect(scan.hasPuppets)
        #expect(scan.hasTextLayers)
        #expect(scan.has3DModels)
        #expect(scan.hasSound)
        #expect(scan.hasAudioResponse)
        #expect(Set(scan.audioEvidence) == [
            .init(kind: .shaderUniform, file: "shaders/effects/custom_bars.frag", detail: "g_AudioSpectrum16Left"),
            .init(kind: .shaderUniform, file: "shaders/effects/custom_bars.frag", detail: "g_AudioSpectrum16Right"),
            .init(kind: .script, file: "scene.json", detail: "registerAudioBuffers"),
            .init(kind: .audioProcessingMode, file: "particles/rain.json", detail: "audioprocessingmode 1"),
        ])

        #expect(scan.modelFiles == [
            SceneScan.ModelFile(name: "models/girl_puppet.mdl", stamps: MDLStamps(data: SceneFixture.mdl(["MDLV0023", "MDLS0004", "MDAT0001", "MDLA0005"])), isPuppet: true),
            SceneScan.ModelFile(name: "models/statue.mdl", stamps: MDLStamps(data: SceneFixture.mdl(["MDLV0016"])), isPuppet: false),
        ])
        #expect(scan.mdlVersions == ["MDAT0001", "MDLA0005", "MDLS0004", "MDLV0016", "MDLV0023"])

        #expect(scan.textures.count == 4)
        #expect(scan.textures.containerVersions == ["TEXB0003": 2, "TEXB0004": 1])
        #expect(scan.textures.formats == ["RGBA8888": 3])
        #expect(scan.textures.sprites == 1)
        #expect(scan.textures.videos == 1)
        #expect(scan.textures.embeddedImages == 0)
        #expect(scan.textures.nonZeroTEXB4 == 0)
        #expect(Array(scan.textures.failures.keys) == ["materials/broken.tex"])
        #expect(scan.issues.isEmpty)
    }

    @Test func scanningAnOpenArchiveGivesTheSameResult() throws {
        let dir = try TempDir()
        let url = try dir.write("scene.pkg", try SceneFixture.package())
        let fromPath = try SceneScan.scan(path: url)
        let fromArchive = SceneScan.scan(archive: try PKGArchive(data: try SceneFixture.package()), name: "scene.pkg")
        #expect(fromPath == fromArchive)
    }

    @Test func scansAnItemFolderAndLetsLooseFilesWin() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "scene", "file": "scene.json", "title": "T"}"#)
        try dir.write("scene.pkg", try SceneFixture.package())
        var scan = try SceneScan.scan(path: dir.url)
        #expect(scan.projectKind == .scene)
        #expect(scan.packages.count == 1)
        #expect(scan.objectCount == 9)
        // project.json itself is one more JSON file of the item.
        #expect(scan.entriesByKind["json"]?.count == 11)
        #expect(scan.issues.isEmpty)

        // An editor project keeps scene.json loose in the folder; it is preferred over the package.
        try dir.write("scene.json", #"{"objects": [{"id": 1, "text": "hello"}]}"#)
        scan = try SceneScan.scan(path: dir.url)
        #expect(scan.objectCount == 1)
        #expect(scan.objectKinds == ["text": 1])
        #expect(scan.entriesByKind["json"]?.count == 11)
    }

    @Test func aFolderWithOnlyLooseFilesIsScanned() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "scene", "file": "scene.json"}"#)
        for (name, data) in try SceneFixture.files() { try dir.write(name, data) }
        let scan = try SceneScan.scan(path: dir.url)
        #expect(scan.packages.isEmpty)
        #expect(scan.objectCount == 9)
        #expect(scan.hasPuppets)
        #expect(scan.textures.count == 4)
        #expect(scan.shaders.first { $0.name == "effects/custom_bars" }?.isInItem == true)
    }

    @Test func anAssetsRootResolvesWhatTheItemDoesNotCarry() throws {
        let dir = try TempDir()
        let package = try dir.write("item/scene.pkg", try SceneFixture.package())
        try dir.write("assets/effects/waterripple/effect.json", #"{"passes": [{"material": "materials/effects/waterripple.json"}]}"#)
        try dir.write("assets/materials/effects/waterripple.json", #"{"passes": [{"shader": "effects/waterripple"}]}"#)
        try dir.write("assets/shaders/effects/waterripple.frag", "uniform float g_AudioSpectrum64Left[64];\nvoid main() {}\n")
        try dir.write("assets/shaders/genericimage2.frag", "void main() {}\n")
        let scan = try SceneScan.scan(path: package, assetsRoot: dir.file("assets"))
        #expect(scan.unresolvedReferences == ["materials/util/helper.json"])
        #expect(scan.shaders.contains(SceneScan.ShaderUse(name: "effects/waterripple", isInItem: false, wasInspected: true)))
        #expect(scan.shaders.contains(SceneScan.ShaderUse(name: "genericimage2", isInItem: false, wasInspected: true)))
        #expect(scan.shaders.contains(SceneScan.ShaderUse(name: "genericparticle", isInItem: false, wasInspected: false)))
        #expect(scan.uninspectedShaderCount == 1)
        #expect(scan.audioEvidence.contains(.init(kind: .shaderUniform, file: "shaders/effects/waterripple.frag", detail: "g_AudioSpectrum64Left")))

        let ignored = try SceneScan.scan(path: package, assetsRoot: dir.file("no-such-folder"))
        #expect(ignored.issues.contains { $0.contains("assets root") })
    }

    @Test func aPlainSceneHasNoFeatures() throws {
        let dir = try TempDir()
        let files: [(String, Data)] = [
            ("scene.json", Data(#"{"objects": [{"id": 1, "image": "models/a.json"}]}"#.utf8)),
            ("models/a.json", Data(#"{"material": "materials/a.json"}"#.utf8)),
            ("materials/a.json", Data(#"{"passes": [{"shader": "genericimage2", "textures": ["a"]}]}"#.utf8)),
        ]
        let scan = try SceneScan.scan(path: try dir.write("scene.pkg", PKGFixture(files: files).build()))
        #expect(!scan.hasScripts)
        #expect(!scan.hasParticles)
        #expect(!scan.hasPuppets)
        #expect(!scan.hasTextLayers)
        #expect(!scan.has3DModels)
        #expect(!scan.hasSound)
        #expect(!scan.hasAudioResponse)
        #expect(scan.mdlVersions.isEmpty)
        #expect(scan.objectKinds == ["image": 1])
        // The stock shader is not in the item, so audio response cannot be ruled out, and that is said.
        #expect(scan.uninspectedShaderCount == 1)
        #expect(scan.unresolvedReferences.isEmpty)
    }

    @Test func problemsAreReportedNotFatal() throws {
        let dir = try TempDir()
        // A scene description that is not JSON.
        var scan = try SceneScan.scan(path: try dir.write("a/scene.pkg", PKGFixture(files: [("scene.json", Data("{ nope".utf8))]).build()))
        #expect(scan.sceneFile == nil)
        #expect(scan.issues.contains { $0.contains("scene.json") })

        // No scene description at all.
        scan = try SceneScan.scan(path: try dir.write("b/scene.pkg", PKGFixture(files: [("readme.txt", Data("x".utf8))]).build()))
        #expect(scan.issues.contains { $0.contains("no scene description") })
        #expect(scan.entriesByKind["other"]?.count == 1)

        // A scene without objects, and a referenced file that is damaged.
        scan = try SceneScan.scan(path: try dir.write("c/scene.pkg", PKGFixture(files: [
            ("scene.json", Data(#"{"general": {}, "extra": {"image": "models/bad.json"}}"#.utf8)), ("models/bad.json", Data("[1, 2".utf8)),
        ]).build()))
        #expect(scan.issues.contains { $0.contains("objects") })
        #expect(scan.issues.contains { $0.contains("models/bad.json") })

        // Entries outside the file are left out and counted.
        var damaged = PKGFixture(files: [("scene.json", Data(#"{"objects": []}"#.utf8))])
        damaged.table.append(.init(name: Array("materials/gone.tex".utf8), offset: 9999, length: 50))
        scan = try SceneScan.scan(path: try dir.write("d/scene.pkg", damaged.build()))
        #expect(scan.entryCount == 1)
        #expect(scan.issues.contains { $0.contains("outside the file") })

        // A video item has no scene.
        try dir.write("video/project.json", #"{"type": "video", "file": "clip.mp4"}"#)
        try dir.write("video/clip.mp4", Data([0, 0, 0, 24]))
        scan = try SceneScan.scan(path: dir.file("video"))
        #expect(scan.projectKind == .video)
        #expect(scan.sceneFile == nil)
        #expect(scan.entriesByKind["video"]?.count == 1)
        #expect(scan.issues.contains { $0.contains("only scenes") })

        // A folder without project.json is still listed.
        try dir.write("loose/scene.json", #"{"objects": []}"#)
        scan = try SceneScan.scan(path: dir.file("loose"))
        #expect(scan.sceneFile == "scene.json")
        #expect(scan.issues.contains { $0.contains("no project.json") })
    }

    @Test func whatCannotBeOpenedIsATypedError() throws {
        let dir = try TempDir()
        #expect(errorKind { _ = try SceneScan.scan(path: dir.file("absent.pkg")) } == "io")
        let notAPackage = try dir.write("file.pkg", Data("hello, this is text".utf8))
        #expect(errorKind { _ = try SceneScan.scan(path: notAPackage) } == "badMagic")
    }

    @Test func referenceLoopsEnd() throws {
        let dir = try TempDir()
        let files: [(String, Data)] = [
            ("scene.json", Data(#"{"objects": [{"id": 1, "particle": "particles/a.json"}]}"#.utf8)),
            ("particles/a.json", Data(#"{"children": [{"name": "particles/b.json"}]}"#.utf8)),
            ("particles/b.json", Data(#"{"children": [{"name": "particles/a.json"}, {"name": "scene.json"}]}"#.utf8)),
        ]
        let scan = try SceneScan.scan(path: try dir.write("scene.pkg", PKGFixture(files: files).build()))
        #expect(scan.objectCount == 1)
        #expect(scan.unresolvedReferences.isEmpty)
    }

    @Test func objectKindFollowsTheKeys() throws {
        #expect(SceneScan.objectKind(["image": "models/a.json"]) == "image")
        #expect(SceneScan.objectKind(["particle": ["emitter": []]]) == "particle")
        #expect(SceneScan.objectKind(["sound": ["a.mp3"]]) == "sound")
        #expect(SceneScan.objectKind(["text": "x"]) == "text")
        #expect(SceneScan.objectKind(["light": "point"]) == "light")
        #expect(SceneScan.objectKind(["model": "models/a.mdl"]) == "model")
        #expect(SceneScan.objectKind(["shape": "quad"]) == "shape")
        #expect(SceneScan.objectKind(["camera": "main"]) == "camera")
        #expect(SceneScan.objectKind(["name": "folder", "image": nil]) == "group")
        #expect(SceneScan.objectKind("not an object") == "invalid")
    }
}

@Suite struct MDLStampsTests {
    @Test func readsTheSectionStamps() {
        let full = MDLStamps(data: SceneFixture.mdl(["MDLV0023", "MDLS0004", "MDAT0001", "MDLA0005"]))
        #expect(full.model == "MDLV0023")
        #expect(full.skeleton == "MDLS0004")
        #expect(full.attachments == "MDAT0001")
        #expect(full.animation == "MDLA0005")
        #expect(full.all == ["MDLV0023", "MDLS0004", "MDAT0001", "MDLA0005"])

        let meshOnly = MDLStamps(data: SceneFixture.mdl(["MDLV0013"]))
        #expect(meshOnly.all == ["MDLV0013"])
    }

    @Test func ignoresLookAlikesAndShortData() {
        // "MDLS" followed by letters is not a stamp; the real one comes later.
        var data = Data("MDLV0021".utf8)
        data.append(Data("....MDLSKIN.MDLA....MDLS0002....MDLA00".utf8))
        let stamps = MDLStamps(data: data)
        #expect(stamps.model == "MDLV0021")
        #expect(stamps.skeleton == "MDLS0002")
        #expect(stamps.animation == nil)

        #expect(MDLStamps(data: Data()).all.isEmpty)
        #expect(MDLStamps(data: Data("MDL".utf8)).all.isEmpty)
        #expect(MDLStamps(data: Data("XXXXMDLV0001".utf8)).model == nil)

        // A slice of a larger buffer.
        var outer = Data(repeating: 0x20, count: 11)
        outer.append(SceneFixture.mdl(["MDLV0023", "MDLA0003"]))
        let slice = outer[11...]
        #expect(MDLStamps(data: slice).all == ["MDLV0023", "MDLA0003"])
    }
}
