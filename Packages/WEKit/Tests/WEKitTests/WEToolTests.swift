import Foundation
import Testing
@testable import WEKit
import WEToolCore

@Suite struct WEToolTests {
    @Test func usageErrorsExitWith64() {
        for arguments in [[], ["frobnicate"], ["pkg"], ["pkg", "explode"], ["tex"], ["tex", "jpeg"], ["info"], ["info", "a", "b"],
                          ["pkg", "list"], ["pkg", "extract", "only-one"], ["tex", "png", "a.tex"], ["scan"],
                          ["info", "x", "--bogus"], ["tex", "png", "a.tex", "b.png", "--level"], ["tex", "png", "a.tex", "b.png", "--image", "two"],
                          ["tex", "png", "a.tex", "b.png", "--image", "-1"], ["scan", "x", "--assets"]] as [[String]] {
            let result = WETool.run(arguments)
            #expect(result.exitCode == 64, "\(arguments)")
            #expect(result.errorOutput.contains("usage:"), "\(arguments)")
            #expect(result.output.isEmpty)
        }
    }

    @Test func helpPrintsTheUsage() {
        let result = WETool.run(["help"])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("wetool pkg extract"))
        #expect(result.errorOutput.isEmpty)
    }

    @Test func failuresExitWith1AndSayWhy() throws {
        let dir = try TempDir()
        let text = try dir.write("notes.txt", "plain text, long enough to be read as a header")
        let cases: [[String]] = [
            ["info", dir.file("absent").path],
            ["info", dir.url.path],
            ["pkg", "list", dir.file("absent.pkg").path],
            ["pkg", "list", text.path],
            ["pkg", "extract", text.path, dir.file("out").path],
            ["tex", "info", text.path],
            ["tex", "info", dir.file("absent.tex").path],
            ["tex", "png", text.path, dir.file("o.png").path],
            ["scan", dir.file("absent").path],
            ["scan", text.path],
        ]
        for arguments in cases {
            let result = WETool.run(arguments)
            #expect(result.exitCode == 1, "\(arguments)")
            #expect(result.errorOutput.hasPrefix("wetool: error: "), "\(arguments)")
        }
        #expect(dir.listing() == ["notes.txt"])
    }

    @Test func infoDescribesEveryKindOfItem() throws {
        let dir = try TempDir()
        try dir.write("scene/project.json", ProjectTests.sceneJSON)
        try dir.write("scene/scene.pkg", try SceneFixture.package())
        var result = WETool.run(["info", dir.file("scene").path])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("kind:             scene\n"))
        #expect(result.output.contains("title:            Test Scene\n"))
        #expect(result.output.contains("scene package"))
        #expect(result.output.contains("workshop id:      1234567890\n"))
        #expect(result.output.contains("properties (15):"))
        #expect(result.output.contains("speed  [slider]  \"Speed\"  default 2.5  range 0...10"))
        #expect(result.output.contains("options One=1, Two=2, Text=\"t\""))
        #expect(result.output.contains("preview.jpg (not found)"))

        result = WETool.run(["info", "--json", dir.file("scene").path])
        #expect(result.exitCode == 0)
        let json = try JSONValue.parse(result.output)
        #expect(json["kind"].stringValue == "scene")
        #expect(json["workshopID"].stringValue == "1234567890")
        #expect(json["properties"].arrayValue?.count == 15)
        #expect(json["payload"]["kind"].stringValue == "scene package")
        #expect(json["tags"] == ["Abstract", "Relaxing"])

        try dir.write("video/project.json", #"{"type": "video", "file": "clip.mp4", "title": "V"}"#)
        try dir.write("video/clip.mp4", mp4Bytes)
        #expect(WETool.run(["info", dir.file("video").path]).output.contains("payload:          video file: "))
        // A bare media file is accepted as a video wallpaper.
        result = WETool.run(["info", dir.file("video/clip.mp4").path])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("bare media file"))

        try dir.write("web/project.json", #"{"type": "web", "file": "index.html"}"#)
        try dir.write("web/index.html", "<html></html>")
        #expect(WETool.run(["info", dir.file("web").path]).output.contains("payload:          web page: "))

        try dir.write("app/project.json", #"{"type": "application", "file": "a.exe"}"#)
        #expect(WETool.run(["info", dir.file("app").path]).output.contains("cannot run on macOS"))

        try dir.write("preset/project.json", #"{"dependency": "555", "preset": {"speed": 3}}"#)
        result = WETool.run(["info", dir.file("preset").path])
        #expect(result.output.contains("kind:             preset (from dependencyField)"))
        #expect(result.output.contains("values for Workshop item 555"))
        #expect(result.output.contains("  speed = 3\n"))

        try dir.write("unknown/project.json", #"{"title": "?"}"#)
        result = WETool.run(["info", dir.file("unknown").path])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("kind:             unknown"))
        #expect(result.output.contains("payload:          missing"))
    }

    @Test func controlCharactersFromFilesNeverReachTheTerminal() throws {
        let dir = try TempDir()
        // A title with an escape sequence and a line break that tries to fake an output line.
        try dir.write("item/project.json", #"{"type": "video", "file": "a.mp4", "title": "Nice\u001b[2J\u001b]0;owned\u0007\nkind:             scene", "tags": ["a\u009bb", "c\u007fd"]}"#)
        try dir.write("item/a.mp4", mp4Bytes)
        let text = WETool.run(["info", dir.file("item").path])
        #expect(text.exitCode == 0)
        #expect(!text.output.unicodeScalars.contains { ($0.value < 0x20 && $0 != "\n") || ($0.value >= 0x7F && $0.value <= 0x9F) })
        #expect(text.output.contains("title:            Nice [2J ]0;owned  kind:             scene\n"))
        #expect(text.output.components(separatedBy: "\n").filter { $0.hasPrefix("kind:") } == ["kind:             video"])

        let json = WETool.run(["info", dir.file("item").path, "--json"])
        #expect(!json.output.unicodeScalars.contains { ($0.value < 0x20 && $0 != "\n") || ($0.value >= 0x7F && $0.value <= 0x9F) })
        // The JSON still carries the exact title, escaped.
        #expect(try JSONValue.parse(json.output)["title"].stringValue == "Nice\u{1B}[2J\u{1B}]0;owned\u{07}\nkind:             scene")
        #expect(try JSONValue.parse(json.output)["tags"] == ["a\u{9B}b", "c\u{7F}d"])

        // Entry names of a package and error messages are covered too.
        let package = try dir.write("evil.pkg", PKGFixture(files: [("a\u{1B}[31m.txt", Data("x".utf8))]).build())
        for arguments in [["pkg", "list", package.path], ["pkg", "extract", package.path, dir.file("out").path], ["tex", "info", package.path + "::\u{1B}[0m"]] {
            let result = WETool.run(arguments)
            #expect(!(result.output + result.errorOutput).unicodeScalars.contains { $0.value == 0x1B }, "\(arguments)")
        }
        #expect(WETool.terminalSafe("a\tb\u{1B}c\nd\u{7F}\u{85}e") == "a b c\nd  e")
    }

    @Test func pkgListAndExtract() throws {
        let dir = try TempDir()
        let package = try dir.write("scene.pkg", PKGFixture(version: "PKGV0018", files: PKGArchiveTests.files).build())
        var result = WETool.run(["pkg", "list", package.path])
        #expect(result.exitCode == 0)
        #expect(result.output.hasPrefix("PKGV0018  6 entries"))
        for (name, _) in PKGArchiveTests.files { #expect(result.output.contains(name)) }

        result = WETool.run(["pkg", "list", package.path, "--json"])
        let json = try JSONValue.parse(result.output)
        #expect(json["version"].stringValue == "PKGV0018")
        #expect(json["entries"].arrayValue?.count == 6)
        #expect(json["entries"].arrayValue?[1]["length"].intValue == 200)

        result = WETool.run(["pkg", "extract", package.path, dir.file("out").path])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("extracted 6 files"))
        #expect(try Data(contentsOf: dir.file("out/materials/background.tex")) == PKGArchiveTests.files[1].1)

        // A second run refuses to replace files; --overwrite allows it.
        #expect(WETool.run(["pkg", "extract", package.path, dir.file("out").path]).exitCode == 1)
        #expect(WETool.run(["pkg", "extract", package.path, dir.file("out").path, "--overwrite"]).exitCode == 0)
    }

    @Test func pkgExtractRefusesAHostilePackage() throws {
        let dir = try TempDir()
        let package = try dir.write("in/evil.pkg", PKGFixture(files: [("ok.txt", Data("ok".utf8)), ("../../escaped.txt", Data("evil".utf8))]).build())
        var result = WETool.run(["pkg", "extract", package.path, dir.file("work/out").path])
        #expect(result.exitCode == 1)
        #expect(result.errorOutput.contains("unsafe path"))
        #expect(dir.listing() == ["in/evil.pkg"])

        result = WETool.run(["pkg", "extract", package.path, dir.file("work/out").path, "--skip-invalid"])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("extracted 1 files"))
        #expect(result.output.contains("skipped: unsafe path"))
        #expect(dir.listing() == ["in/evil.pkg", "work/out/ok.txt"])
    }

    @Test func texInfoAndPNG() throws {
        let dir = try TempDir()
        let pixels = gradientPixels(width: 8, height: 4)
        var fixture = TEXFixture.rgba(width: 8, height: 4, pixels: pixels)
        fixture.imageWidth = 6
        fixture.imageHeight = 3
        fixture.images[0][0].lz4 = true
        let tex = try dir.write("a.tex", try fixture.build())

        var result = WETool.run(["tex", "info", tex.path])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("container:        TEXV0005 TEXI0001 TEXB0003\n"))
        #expect(result.output.contains("format:           RGBA8888 (code 0)\n"))
        #expect(result.output.contains("texture size:     8 x 4\n"))
        #expect(result.output.contains("image size:       6 x 3\n"))
        #expect(result.output.contains("payload:          pixels (RGBA8888)\n"))
        #expect(result.output.contains("LZ4 to 128"))

        let json = try JSONValue.parse(WETool.run(["tex", "info", tex.path, "--json"]).output)
        #expect(json["body"].stringValue == "TEXB0003")
        #expect(json["imageSize"] == [6, 3])
        #expect(json["images"].arrayValue?[0].arrayValue?[0]["lz4"].boolValue == true)

        // The default export is the picture inside the padded texture; --full gives the whole level.
        let png = dir.file("a.png")
        result = WETool.run(["tex", "png", tex.path, png.path])
        #expect(result.exitCode == 0)
        #expect(result.output == "wrote 6 x 3 PNG\n")
        let decoded = try TEXImage.decodeImageFile(try Data(contentsOf: png), byteLimit: 1 << 20)
        let whole = try RGBAImage(width: 8, height: 4, pixels: pixels)
        #expect(decoded == (try whole.cropped(width: 6, height: 3)))

        result = WETool.run(["tex", "png", tex.path, png.path, "--full"])
        #expect(result.output == "wrote 8 x 4 PNG\n")
        #expect(try TEXImage.decodeImageFile(try Data(contentsOf: png), byteLimit: 1 << 20) == whole)

        #expect(WETool.run(["tex", "png", tex.path, png.path, "--level", "4"]).exitCode == 1)
        #expect(WETool.run(["tex", "png", tex.path, png.path, "--frame", "0"]).exitCode == 1)
        #expect(WETool.run(["tex", "png", tex.path, png.path, "--frame", "0", "--image", "0"]).exitCode == 64)
        #expect(WETool.run(["tex", "png", tex.path, dir.file("no/such/dir/a.png").path]).exitCode == 1)
    }

    @Test func texCommandsReachIntoAPackage() throws {
        let dir = try TempDir()
        let package = try dir.write("scene.pkg", try SceneFixture.package())

        var result = WETool.run(["tex", "info", package.path + "::materials/girl.tex"])
        #expect(result.exitCode == 0)
        #expect(result.output.contains("TEXB0004"))
        #expect(result.output.contains("frames:           TEXS0003, 2 frames, 0.750 s, frame size 4 x 4"))
        #expect(result.output.contains("TEXB0004 value:   0, read as: zero"))

        let png = dir.file("frame.png")
        result = WETool.run(["tex", "png", package.path + "::materials/girl.tex", png.path, "--frame", "1"])
        #expect(result.exitCode == 0)
        #expect(result.output == "wrote 4 x 4 PNG\n")
        let sheet = try RGBAImage(width: 8, height: 4, pixels: TEXSpriteTests.sheet())
        let frame = try TEXImage.decodeImageFile(try Data(contentsOf: png), byteLimit: 1 << 20)
        #expect(frame.pixel(x: 0, y: 0) == sheet.pixel(x: 4, y: 0))
        #expect(frame.pixel(x: 3, y: 3) == sheet.pixel(x: 7, y: 3))

        // A video texture has no picture; its file can be taken out as it is.
        result = WETool.run(["tex", "info", package.path + "::materials/clip.tex"])
        #expect(result.output.contains("payload:          embedded video (mp4)"))
        result = WETool.run(["tex", "png", package.path + "::materials/clip.tex", png.path])
        #expect(result.exitCode == 1)
        #expect(result.errorOutput.contains("video"))
        let clip = dir.file("clip.mp4")
        result = WETool.run(["tex", "payload", package.path + "::materials/clip.tex", clip.path])
        #expect(result.exitCode == 0)
        #expect(try Data(contentsOf: clip) == mp4Bytes)

        #expect(WETool.run(["tex", "info", package.path + "::materials/absent.tex"]).exitCode == 1)
        #expect(WETool.run(["tex", "info", package.path + "::materials/broken.tex"]).exitCode == 1)
    }

    @Test func texInfoShowsHowTheTEXB0004ValueWasRead() throws {
        let dir = try TempDir()
        let flagged = try dir.write("mp4.tex", try TEXB4Tests.mp4Fixture().build())
        var result = WETool.run(["tex", "info", flagged.path])
        #expect(result.output.contains("TEXB0004 value:   1, read as: MP4 flag"))
        #expect(result.output.contains("prelude 1 2 {\"condition\":\"v\"} 1"))

        let variant = try dir.write("variant.tex", try TEXB4Tests.variantFixture(pixels: gradientPixels(width: 4, height: 4)).build())
        result = WETool.run(["tex", "info", variant.path])
        #expect(result.output.contains("TEXB0004 value:   2, read as: variant records (fallback reading, one reference)"))
        #expect(result.output.contains("variant: id 1, key 10"))
        #expect(result.output.contains("1 variant patches"))
    }

    @Test func scanPrintsTheSummary() throws {
        let dir = try TempDir()
        let package = try dir.write("scene.pkg", try SceneFixture.package())
        var result = WETool.run(["scan", package.path])
        #expect(result.exitCode == 0)
        for expected in [
            "package:          scene.pkg  PKGV0021  20 entries",
            "objects:          9: group 1, image 3, light 1, model 1, particle 1, sound 1, text 1\n",
            "scripts:          yes (2 scripted values)\n",
            "particles:        yes\n",
            "puppet models:    yes\n",
            "text layers:      yes\n",
            "3D models:        yes\n",
            "audio response:   yes (2 referenced shaders are not in the item and were not inspected)\n",
            "shaderUniform: g_AudioSpectrum16Left in shaders/effects/custom_bars.frag",
            "models/girl_puppet.mdl: MDLV0023 MDLS0004 MDAT0001 MDLA0005  [puppet]",
            "models/statue.mdl: MDLV0016\n",
            "effects/custom_bars [in item]",
            "unreadable texture materials/broken.tex",
            "not in the item (expected in the shared assets tree): 2\n",
        ] {
            #expect(result.output.contains(expected), "missing: \(expected)")
        }

        result = WETool.run(["scan", package.path, "--json"])
        let json = try JSONValue.parse(result.output)
        #expect(json["features"]["audioResponse"].boolValue == true)
        #expect(json["features"]["puppets"].boolValue == true)
        #expect(json["mdlVersions"].arrayValue?.count == 5)
        #expect(json["objectKinds"]["image"].intValue == 3)
        #expect(json["textures"]["containerVersions"]["TEXB0004"].intValue == 1)
        #expect(json["packages"].arrayValue?[0]["version"].stringValue == "PKGV0021")
    }
}
