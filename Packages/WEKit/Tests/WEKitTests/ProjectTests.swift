import Foundation
import Testing
@testable import WEKit

@Suite struct ProjectTests {
    static let sceneJSON = """
        {
          "contentrating": "Everyone",
          "description": "A test scene",
          "file": "scene.json",
          "general": {
            "supportsaudioprocessing": true,
            "localization": {"en-us": {"ui_speed": "Speed"}, "de-de": {"ui_speed": "Tempo"}},
            "properties": {
              "schemecolor": {"order": 0, "text": "ui_browse_properties_scheme_color", "type": "color", "value": "0.5 0.25 1"},
              "speed": {"order": 2, "text": "ui_speed", "type": "slider", "min": 0, "max": 10, "step": 0.5, "value": 2.5},
              "heading": {"order": 1, "text": "<h3>Motion</h3>"},
              "show": {"order": 2, "text": "Show clock", "type": "bool", "value": true},
              "style": {"order": 3, "text": "Style", "type": "combo", "value": 2,
                        "options": [{"label": "One", "value": 1}, {"label": "Two", "value": 2}, {"label": "Text", "value": "t"}]},
              "caption": {"order": 4, "text": "Caption", "type": "textinput", "value": "hello", "condition": "show.value == true"},
              "note": {"order": 5, "text": "Only a label", "type": "text"},
              "picture": {"order": 6, "text": "Picture", "type": "file", "value": ""},
              "folder": {"order": 7, "text": "Folder", "type": "directory", "mode": "fetchall", "value": ""},
              "layer": {"order": 8, "text": "Layer", "type": "scenetexture", "value": "materials/a.tex"},
              "key": {"order": 9, "text": "Key", "type": "usershortcut", "value": ""},
              "group": {"order": 10, "text": "Group", "type": "group"},
              "odd": {"order": 11, "text": "Odd", "type": "hologram", "value": 3},
              "legacy": {"index": 12, "text": "Old style", "type": "slider", "value": "7"},
              "broken": 5
            }
          },
          "preview": "preview.jpg",
          "tags": ["Abstract", "Relaxing"],
          "title": "Test Scene",
          "type": "Scene",
          "visibility": "public",
          "workshopid": "1234567890"
        }
        """

    @Test func readsASceneProject() throws {
        let project = try Project(data: Data(Self.sceneJSON.utf8))
        #expect(project.kind == .scene)
        #expect(project.kindSource == .declaredType)
        #expect(project.rawType == "Scene")
        #expect(project.file == "scene.json")
        #expect(project.title == "Test Scene")
        #expect(project.description == "A test scene")
        #expect(project.preview == "preview.jpg")
        #expect(project.tags == ["Abstract", "Relaxing"])
        #expect(project.contentRating == "Everyone")
        #expect(project.visibility == "public")
        #expect(project.workshopID == "1234567890")
        #expect(project.dependency == nil)
        #expect(project.presetValues.isEmpty)
        #expect(project.supportsAudioProcessing)
        #expect(project.issues.isEmpty)
        #expect(project.localized("ui_speed") == "Speed")
        #expect(project.localized("ui_speed", language: "de-de") == "Tempo")
        #expect(project.localized("ui_unknown") == "ui_unknown")
        #expect(project.localized("Plain label") == "Plain label")
    }

    @Test func propertiesAreTypedAndOrdered() throws {
        let project = try Project(data: Data(Self.sceneJSON.utf8))
        // Sorted by order; "speed" and "show" share order 2 and keep their file order.
        #expect(project.properties.map(\.name) == [
            "schemecolor", "heading", "speed", "show", "style", "caption", "note", "picture", "folder", "layer", "key",
            "group", "odd", "legacy", "broken",
        ])
        func property(_ name: String) throws -> UserProperty {
            try #require(project.properties.first { $0.name == name })
        }

        let color = try property("schemecolor")
        #expect(color.kind == .color)
        #expect(color.defaultValue == .color(red: 0.5, green: 0.25, blue: 1))

        let slider = try property("speed")
        #expect(slider.kind == .slider)
        #expect(slider.defaultValue == .number(2.5))
        #expect(slider.minimum == 0)
        #expect(slider.maximum == 10)
        #expect(slider.step == 0.5)
        #expect(slider.label == "ui_speed")

        #expect(try property("show").defaultValue == .bool(true))

        let combo = try property("style")
        #expect(combo.kind == .combo)
        // The authored JSON type of a combo value is kept: a number stays a number.
        #expect(combo.defaultValue == .choice(.int(2)))
        #expect(combo.options.map(\.label) == ["One", "Two", "Text"])
        #expect(combo.options.map(\.value) == [.int(1), .int(2), .string("t")])

        let caption = try property("caption")
        #expect(caption.kind == .textinput)
        #expect(caption.defaultValue == .string("hello"))
        #expect(caption.condition == "show.value == true")

        #expect(try property("note").kind == .text)
        #expect(try property("note").defaultValue == nil)
        #expect(try property("picture").kind == .file)
        #expect(try property("folder").kind == .directory)
        #expect(try property("folder").mode == "fetchall")
        #expect(try property("layer").kind == .scenetexture)
        #expect(try property("layer").defaultValue == .string("materials/a.tex"))
        #expect(try property("key").kind == .usershortcut)
        #expect(try property("group").kind == .group)
        // No type and no value: a heading.
        #expect(try property("heading").kind == .group)

        let odd = try property("odd")
        #expect(odd.kind == .unknown)
        #expect(odd.rawType == "hologram")
        #expect(odd.defaultValue == nil)
        #expect(odd.rawDefault == .int(3))

        let legacy = try property("legacy")
        #expect(legacy.order == 12)
        #expect(legacy.defaultValue == .number(7))

        // A property that is not an object is kept as unknown instead of failing the file.
        #expect(try property("broken").kind == .unknown)
    }

    @Test(arguments: [
        ("video", "clip.mp4", Project.Kind.video),
        ("Video", "clip.webm", Project.Kind.video),
        ("web", "index.html", Project.Kind.web),
        ("WEB", "index.html", Project.Kind.web),
        ("application", "game.exe", Project.Kind.application),
        ("scene", "scene.json", Project.Kind.scene),
        (" scene ", "scene.json", Project.Kind.scene),
    ])
    func declaredKinds(type: String, file: String, expected: Project.Kind) throws {
        let project = try Project(json: ["type": .string(type), "file": .string(file), "title": "T"])
        #expect(project.kind == expected)
        #expect(project.kindSource == .declaredType)
        #expect(project.file == file)
        #expect(project.issues.isEmpty)
    }

    @Test func aPresetHasNoTypeButADependency() throws {
        let text = #"{"dependency": 987654321, "preset": {"schemecolor": "1 0 0", "speed": 4, "show": false}, "title": "My preset", "workshopid": 111}"#
        let project = try Project(data: Data(text.utf8))
        #expect(project.kind == .preset)
        #expect(project.kindSource == .dependencyField)
        #expect(project.dependency == "987654321")
        #expect(project.workshopID == "111")
        #expect(project.presetValues.map(\.name) == ["schemecolor", "speed", "show"])
        #expect(project.presetValues[1].value == .int(4))
        #expect(project.file == nil)
    }

    @Test func aTypedItemKeepsItsKindEvenWithADependency() throws {
        let project = try Project(json: ["type": "scene", "file": "scene.json", "dependency": "42"])
        #expect(project.kind == .scene)
        #expect(project.dependency == "42")
    }

    @Test func aMissingTypeIsInferredFromTheFileAndSaidSo() throws {
        let video = try Project(json: ["file": "movie.MP4", "title": "x"])
        #expect(video.kind == .video)
        #expect(video.kindSource == .fileExtension)
        #expect(video.issues.count == 1)

        #expect(try Project(json: ["file": "sub/index.htm"]).kind == .web)
        #expect(try Project(json: ["file": "scene.json"]).kind == .scene)
        #expect(try Project(json: ["file": "scene.pkg"]).kind == .scene)
    }

    @Test func anItemWithNothingUsableIsUnknown() throws {
        let empty = try Project(json: [:])
        #expect(empty.kind == .unknown)
        #expect(empty.kindSource == .none)

        let strange = try Project(json: ["type": "hologram", "file": "thing.bin"])
        #expect(strange.kind == .unknown)
        #expect(strange.rawType == "hologram")
        #expect(strange.issues.contains { $0.contains("unknown type") })
    }

    @Test func workshopIDIsReadFromNumbersAndStrings() throws {
        #expect(try Project(json: ["workshopid": 3012345678]).workshopID == "3012345678")
        #expect(try Project(json: ["workshopid": "3012345678"]).workshopID == "3012345678")
        #expect(try Project(json: ["workshopid": .double(3012345678.0)]).workshopID == "3012345678")
        #expect(try Project(json: ["workshopid": ""]).workshopID == nil)
        #expect(try Project(json: ["workshopid": -5]).workshopID == nil)
        #expect(try Project(json: ["workshopid": .double(1.5)]).workshopID == nil)
        #expect(try Project(json: ["workshopid": [1]]).workshopID == nil)
        let odd = try Project(json: ["workshopid": "abc"])
        #expect(odd.workshopID == "abc")
        #expect(!odd.issues.isEmpty)
    }

    @Test func wrongTypesAreSkippedNotFatal() throws {
        let text = #"{"type": "video", "file": "a.mp4", "title": 5, "tags": "Solo", "general": [], "preview": {"x": 1}, "preset": 3}"#
        let project = try Project(data: Data(text.utf8))
        #expect(project.kind == .video)
        #expect(project.title == nil)
        #expect(project.tags == ["Solo"])
        #expect(project.preview == nil)
        #expect(project.properties.isEmpty)
        #expect(project.issues.count == 4)
    }

    @Test func toleratesByteOrderMarkCommentsAndTrailingCommas() throws {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("{ // comment\n \"type\": \"web\", \"file\": \"index.html\", }".utf8))
        #expect(try Project(data: data).kind == .web)
    }

    @Test func rejectsWhatIsNotAProject() {
        #expect(errorKind { _ = try Project(data: Data("[1, 2]".utf8)) } == "invalid")
        #expect(errorKind { _ = try Project(data: Data("\"text\"".utf8)) } == "invalid")
        #expect(errorKind { _ = try Project(data: Data("not json".utf8)) } == "json")
        #expect(errorKind { _ = try Project(data: Data()) } == "json")
        #expect(errorKind { _ = try Project(data: Data([0xFF, 0x00, 0x12, 0x80])) } == "json")
    }

    @Test func colorParsing() {
        #expect(UserProperty.color(.string("1 0.5 0")) == .color(red: 1, green: 0.5, blue: 0))
        #expect(UserProperty.color([0.1, 0.2, 0.3]) == .color(red: 0.1, green: 0.2, blue: 0.3))
        #expect(UserProperty.color(.string("1 0")) == nil)
        #expect(UserProperty.color(.string("a b c")) == nil)
        #expect(UserProperty.color(.int(5)) == nil)
    }
}

@Suite struct WallpaperItemTests {
    @Test func sceneWithPackage() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "scene", "file": "scene.json", "title": "S", "preview": "preview.gif"}"#)
        try dir.write("scene.pkg", PKGFixture(files: [("scene.json", Data("{}".utf8))]).build())
        try dir.write("preview.gif", Data("GIF89a".utf8))
        let item = try WallpaperItem.load(folder: dir.url)
        #expect(item.kind == .scene)
        #expect(item.payload == .scenePackage(dir.file("scene.pkg"), sceneFile: "scene.json"))
        #expect(item.previewURL?.lastPathComponent == "preview.gif")
        #expect(item.issues.isEmpty)
        #expect(!item.isBareMediaFile)
    }

    @Test func sceneWithLooseJSONWinsOverThePackage() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "scene", "file": "scene.json"}"#)
        try dir.write("scene.json", "{}")
        try dir.write("scene.pkg", PKGFixture(files: []).build())
        #expect(try WallpaperItem.load(folder: dir.url).payload == .looseScene(dir.file("scene.json")))
    }

    @Test func gifScenePackageIsFound() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "scene", "file": "scene.json"}"#)
        try dir.write("gifscene.pkg", PKGFixture(files: []).build())
        #expect(try WallpaperItem.load(folder: dir.url).payload == .scenePackage(dir.file("gifscene.pkg"), sceneFile: "scene.json"))
    }

    @Test func videoAndWebPayloads() throws {
        let video = try TempDir()
        try video.write("project.json", #"{"type": "video", "file": "clip.mp4"}"#)
        try video.write("clip.mp4", Data([0, 0, 0, 24]))
        #expect(try WallpaperItem.load(folder: video.url).payload == .video(video.file("clip.mp4")))

        let web = try TempDir()
        try web.write("project.json", #"{"type": "web", "file": "site/index.html"}"#)
        try web.write("site/index.html", "<html></html>")
        #expect(try WallpaperItem.load(folder: web.url).payload == .web(web.file("site/index.html")))
    }

    @Test func applicationAndPresetAreReportedNotRun() throws {
        let app = try TempDir()
        try app.write("project.json", #"{"type": "application", "file": "game.exe"}"#)
        try app.write("game.exe", Data("MZ".utf8))
        #expect(try WallpaperItem.load(folder: app.url).payload == .application(app.file("game.exe")))

        let preset = try TempDir()
        try preset.write("project.json", #"{"dependency": "777", "preset": {"a": 1}}"#)
        #expect(try WallpaperItem.load(folder: preset.url).payload == .preset(dependency: "777"))
    }

    @Test func missingPayloadIsStatedNotGuessed() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "video", "file": "gone.mp4"}"#)
        guard case .missing(let reason) = try WallpaperItem.load(folder: dir.url).payload else {
            Issue.record("expected a missing payload")
            return
        }
        #expect(reason.contains("gone.mp4"))

        let scene = try TempDir()
        try scene.write("project.json", #"{"type": "scene", "file": "scene.json"}"#)
        guard case .missing = try WallpaperItem.load(folder: scene.url).payload else {
            Issue.record("expected a missing payload")
            return
        }
    }

    @Test(arguments: ["../outside.mp4", "/etc/hosts", "a/../../outside.mp4", "C:\\\\clip.mp4", "..\\\\outside.mp4"])
    func payloadPathsThatLeaveTheFolderAreRefused(file: String) throws {
        let parent = try TempDir()
        try parent.write("outside.mp4", Data([1]))
        try parent.write("item/project.json", "{\"type\": \"video\", \"file\": \"\(file)\", \"preview\": \"\(file)\"}")
        let item = try WallpaperItem.load(folder: parent.file("item"))
        guard case .missing = item.payload else {
            Issue.record("the payload \(file) must not resolve")
            return
        }
        #expect(item.previewURL == nil)
        #expect(item.issues.contains { $0.contains("unsafe path") })
    }

    @Test func aSymbolicLinkOutOfTheFolderIsRefused() throws {
        let parent = try TempDir()
        try parent.write("secret.mp4", Data([1, 2, 3]))
        try parent.write("item/project.json", #"{"type": "video", "file": "link.mp4"}"#)
        try FileManager.default.createSymbolicLink(at: parent.file("item/link.mp4"), withDestinationURL: parent.file("secret.mp4"))
        let item = try WallpaperItem.load(folder: parent.file("item"))
        guard case .missing = item.payload else {
            Issue.record("a link out of the folder must not resolve")
            return
        }
        #expect(item.issues.contains { $0.contains("symbolic link") })
    }

    @Test func theSameFolderResolvesUnderEverySpellingOfItsPath() throws {
        // /var is a link to /private/var. Missing files (no preview, scene.json only in the package)
        // must not be mistaken for links out of the folder, whichever spelling the caller uses.
        let dir = try TempDir()
        try dir.write("item/project.json", #"{"type": "scene", "file": "scene.json", "preview": "preview.jpg"}"#)
        try dir.write("item/scene.pkg", PKGFixture(files: [("scene.json", Data(#"{"objects": []}"#.utf8))]).build())
        try FileManager.default.createSymbolicLink(at: dir.file("alias"), withDestinationURL: dir.file("item"))

        let real = URL(fileURLWithPath: SafePath.canonicalPath(dir.file("item")))
        let spellings = [dir.file("item"), real, dir.file("alias"), dir.file("item/../item"), dir.file("item/")]
        #expect(real.path.hasPrefix("/private/"))
        for folder in spellings {
            let item = try WallpaperItem.load(folder: folder)
            #expect(item.issues.isEmpty, "\(folder.path): \(item.issues)")
            guard case .scenePackage = item.payload else {
                Issue.record("no package found through \(folder.path)")
                continue
            }
            let scan = try SceneScan.scan(path: folder)
            #expect(scan.issues.isEmpty, "\(folder.path): \(scan.issues)")
            #expect(scan.entriesByKind["json"]?.count == 2)
        }

        // Existing files resolve too.
        try dir.write("item/preview.jpg", Data([0xFF, 0xD8, 0xFF]))
        for folder in spellings {
            #expect(try WallpaperItem.load(folder: folder).previewURL != nil, "\(folder.path)")
        }
    }

    @Test func canonicalPathHandlesMissingTails() throws {
        let dir = try TempDir()
        let real = SafePath.canonicalPath(dir.url)
        #expect(SafePath.canonicalPath(dir.file("a/b/c.txt")) == real + "/a/b/c.txt")
        #expect(SafePath.canonicalPath(URL(fileURLWithPath: "/")) == "/")
        #expect(SafePath.canonicalPath(URL(fileURLWithPath: "/definitely-not-here-\(UUID().uuidString)/x")).hasSuffix("/x"))
    }

    @Test func folderProblemsAreTypedErrors() throws {
        let dir = try TempDir()
        #expect(errorKind { _ = try WallpaperItem.load(folder: dir.file("nothing")) } == "io")
        #expect(errorKind { _ = try WallpaperItem.load(folder: dir.url) } == "notFound")
        try dir.write("file.txt", "x")
        #expect(errorKind { _ = try WallpaperItem.load(folder: dir.file("file.txt")) } == "io")
        try dir.write("bad/project.json", "{ this is not json")
        #expect(errorKind { _ = try WallpaperItem.load(folder: dir.file("bad")) } == "json")
    }

    @Test func aBareMediaFileIsAVideoWallpaper() throws {
        let dir = try TempDir()
        let clip = try dir.write("Evening Rain.MP4", Data([0, 0, 0, 24]))
        let item = try WallpaperItem.resolve(path: clip)
        #expect(item.kind == .video)
        #expect(item.isBareMediaFile)
        #expect(item.payload == .video(clip))
        #expect(item.project.title == "Evening Rain")
        #expect(item.folder == nil)

        let text = try dir.write("notes.txt", "x")
        #expect(errorKind { _ = try WallpaperItem.resolve(path: text) } == "unsupported")
        #expect(errorKind { _ = try WallpaperItem.resolve(path: dir.file("absent.mp4")) } == "io")
    }

    @Test func resolveAcceptsAFolder() throws {
        let dir = try TempDir()
        try dir.write("project.json", #"{"type": "web", "file": "index.html"}"#)
        try dir.write("index.html", "<html></html>")
        #expect(try WallpaperItem.resolve(path: dir.url).kind == .web)
    }
}
