import Foundation
import Testing
@testable import AgentCore

/// A scratch directory that is removed when the test ends.
final class Scratch: Sendable {
    let url: URL

    init() throws {
        // Resolved, because /var is a symbolic link on macOS and the resolver compares real paths.
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        url = base.appendingPathComponent("driftglass-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func write(_ relative: String, _ contents: String) throws -> URL {
        try write(relative, Data(contents.utf8))
    }

    @discardableResult
    func write(_ relative: String, _ contents: Data) throws -> URL {
        let file = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file)
        return file
    }
}

@Suite("project.json through WEKit")
struct ProjectReadingTests {
    private func item(_ json: String, file: String? = "a.mp4") throws -> Result<ResolvedItem, ItemError> {
        let scratch = try Scratch()
        try scratch.write("item/project.json", json)
        if let file { try scratch.write("item/\(file)", "x") }
        return ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path)
    }

    @Test func readsKindFileTitleAndPreview() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"contentrating":"Everyone","file":"rain.mp4","preview":"preview.jpg","title":"Rainy Window","type":"video","workshopid":"123"}"#)
        let media = try scratch.write("item/rain.mp4", "x")
        let preview = try scratch.write("item/preview.jpg", "x")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
        #expect(item.kind == .video)
        #expect(item.payload.path == media.path)
        #expect(item.title == "Rainy Window")
        #expect(item.preview?.path == preview.path)
        #expect(item.project?.workshopID == "123")
        #expect(item.properties.isEmpty)
        #expect(item.preset == nil)
    }

    @Test func typeIsCaseInsensitive() throws {
        let item = try item(#"{"type":"Video","file":"a.mp4"}"#).get()
        #expect(item.kind == .video)
        #expect(item.title == "item")
    }

    @Test func acceptsAByteOrderMarkCommentsAndTrailingCommas() throws {
        let scratch = try Scratch()
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("{ // written by an editor\n\"type\":\"video\",\"file\":\"a.mp4\", }".utf8))
        try scratch.write("item/project.json", data)
        try scratch.write("item/a.mp4", "x")
        #expect(try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get().kind == .video)
    }

    @Test func aMissingTypeIsTakenFromTheExtensionOfTheFile() throws {
        let item = try item(#"{"file":"a.mp4"}"#).get()
        #expect(item.kind == .video)
        #expect(item.issues.contains { $0.contains("assumed from the extension") })
    }

    @Test func rejectsWhatIsNotAProject() throws {
        #expect(try item("not json") == .failure(.projectInvalid("not valid JSON")))
        guard case .failure(.projectInvalid(let array)) = try item("[]") else {
            Issue.record("an array was accepted as a project")
            return
        }
        #expect(array.contains("not an object"))
        guard case .failure(.projectInvalid(let untyped)) = try item(#"{"title":"nothing to show"}"#) else {
            Issue.record("a project without type and file was accepted")
            return
        }
        #expect(untyped.contains("no usable \"type\""))
        guard case .failure(.projectInvalid(let unknown)) = try item(#"{"type":"hologram"}"#) else {
            Issue.record("an unknown type was accepted")
            return
        }
        #expect(unknown.contains("hologram"))
    }
}

@Suite("Web items")
struct WebItemResolutionTests {
    @Test func webItemFolder() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"web","file":"index.html","title":"Clock","general":{"properties":{"speed":{"type":"slider","value":2,"min":0,"max":10,"order":1},"tint":{"type":"color","value":"1 0 0","order":0}}}}"#)
        let page = try scratch.write("item/index.html", "<html></html>")
        let folder = scratch.url.appendingPathComponent("item")
        let item = try ItemResolver.resolve(path: folder.path).get()
        #expect(item.kind == .web)
        #expect(item.payload.path == page.path)
        #expect(item.folder?.path == folder.path)
        #expect(item.title == "Clock")
        // In the order of the item, not of the file.
        #expect(item.properties.map(\.name) == ["tint", "speed"])
    }

    @Test func entryPageInASubfolder() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"web","file":"site\\index.html"}"#)
        let page = try scratch.write("item/site/index.html", "x")
        #expect(try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get().payload.path == page.path)
    }

    @Test func aWebItemWithoutItsPageIsRefused() throws {
        let scratch = try Scratch()
        try scratch.write("gone/project.json", #"{"type":"web","file":"index.html"}"#)
        let gone = scratch.url.appendingPathComponent("gone")
        #expect(ItemResolver.resolve(path: gone.path) == .failure(.mediaMissing(gone.appendingPathComponent("index.html").path)))
        try scratch.write("nofile/project.json", #"{"type":"web"}"#)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("nofile").path) == .failure(.missingFileField))
    }

    @Test func anEntryPageOutsideTheItemFolderIsRefused() throws {
        let scratch = try Scratch()
        let outside = try scratch.write("outside.html", "x")
        try scratch.write("dots/project.json", #"{"type":"web","file":"../outside.html"}"#)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("dots").path) == .failure(.mediaOutsideItem("../outside.html")))
        try scratch.write("link/project.json", #"{"type":"web","file":"index.html"}"#)
        try FileManager.default.createSymbolicLink(at: scratch.url.appendingPathComponent("link/index.html"), withDestinationURL: outside)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("link").path) == .failure(.mediaOutsideItem("index.html")))
    }
}

@Suite("Presets")
struct PresetResolutionTests {
    private func workshop() throws -> Scratch {
        let scratch = try Scratch()
        try scratch.write("431960/1001/project.json", #"{"type":"web","file":"index.html","title":"Base","general":{"properties":{"speed":{"type":"slider","value":2,"min":0,"max":10,"fraction":true},"mode":{"type":"combo","value":"a","options":[{"label":"A","value":"a"},{"label":"B","value":"b"}]}}}}"#)
        try scratch.write("431960/1001/index.html", "x")
        return scratch
    }

    @Test func aPresetShowsItsBaseItemFoundNextToIt() throws {
        let scratch = try workshop()
        try scratch.write("431960/2002/project.json", #"{"dependency":"1001","title":"Fast and B","preset":{"speed":7.5,"mode":"b"}}"#)
        let preset = scratch.url.appendingPathComponent("431960/2002")
        let base = scratch.url.appendingPathComponent("431960/1001")
        let item = try ItemResolver.resolve(path: preset.path).get()
        #expect(item.kind == .web)
        #expect(item.source.path == preset.path)
        #expect(item.folder?.path == base.path)
        #expect(item.payload.path == base.appendingPathComponent("index.html").path)
        #expect(item.title == "Fast and B")
        #expect(item.preset?.dependency == "1001")
        #expect(item.preset?.base.path == base.path)
        #expect(item.preset?.values.map(\.name) == ["speed", "mode"])

        let properties = PropertySet(item: item)
        #expect(properties.issues.isEmpty)
        let states = properties.states()
        #expect(states.first { $0.name == "speed" }?.value == .number(7.5))
        #expect(states.first { $0.name == "speed" }?.source == "preset")
        #expect(states.first { $0.name == "mode" }?.value == .string("b"))
    }

    @Test func aPresetFindsItsBaseItemInTheLibrary() throws {
        let scratch = try workshop()
        try scratch.write("elsewhere/my-preset/project.json", #"{"type":"preset","dependency":1001,"preset":{"speed":1}}"#)
        let library = scratch.url.appendingPathComponent("431960")
        let preset = scratch.url.appendingPathComponent("elsewhere/my-preset")
        let item = try ItemResolver.resolve(path: preset.path, libraryItems: library).get()
        #expect(item.folder?.path == library.appendingPathComponent("1001").path)
        // No title of its own: the title of the base item.
        #expect(item.title == "Base")

        guard case .failure(.presetBaseMissing(let dependency, let searched)) = ItemResolver.resolve(path: preset.path) else {
            Issue.record("a preset without its base item was accepted")
            return
        }
        #expect(dependency == "1001")
        #expect(searched == [scratch.url.appendingPathComponent("elsewhere/1001").path])
    }

    @Test func presetValuesTheBaseItemDoesNotAcceptAreSkippedAndNoted() throws {
        let scratch = try workshop()
        try scratch.write("431960/2003/project.json", #"{"dependency":"1001","preset":{"speed":99,"mode":"zzz","ghost":1,"nested":{"value":[1]}}}"#)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/2003").path).get()
        let properties = PropertySet(item: item)
        #expect(properties.presetValues.isEmpty)
        #expect(properties.issues.count == 4)
        #expect(properties.states().allSatisfy { $0.source == "default" })
    }

    @Test func aPresetStoredAsAnObjectWithAValueIsRead() throws {
        let scratch = try workshop()
        try scratch.write("431960/2004/project.json", #"{"dependency":"1001","preset":{"speed":{"value":3}}}"#)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/2004").path).get()
        #expect(PropertySet(item: item).states().first { $0.name == "speed" }?.value == .number(3))
    }

    @Test func brokenPresetsAreRefusedWithTheReason() throws {
        let scratch = try workshop()
        try scratch.write("431960/3001/project.json", #"{"type":"preset","preset":{"speed":1}}"#)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/3001").path) == .failure(.presetWithoutDependency))

        try scratch.write("431960/3002/project.json", #"{"dependency":"../1001","preset":{}}"#)
        guard case .failure(.projectInvalid(let reason)) = ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/3002").path) else {
            Issue.record("a dependency that is a path was accepted")
            return
        }
        #expect(reason.contains("not a Workshop id"))

        try scratch.write("431960/3003/project.json", #"{"dependency":"3004","preset":{}}"#)
        try scratch.write("431960/3004/project.json", #"{"dependency":"1001","preset":{}}"#)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/3003").path) == .failure(.presetOfPreset("3004")))

        // A preset of an application is refused like the application itself.
        try scratch.write("431960/4001/project.json", #"{"type":"application","file":"thing.exe"}"#)
        try scratch.write("431960/4002/project.json", #"{"dependency":"4001","preset":{}}"#)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/4002").path) == .failure(.unsupportedType("application")))
    }

    @Test func aPresetOfASceneShowsTheScene() throws {
        let scratch = try workshop()
        try scratch.write("431960/5001/project.json", #"{"type":"scene","file":"scene.json","title":"Base scene"}"#)
        let scene = try scratch.write("431960/5001/scene.json", "{}")
        try scratch.write("431960/5002/project.json", #"{"dependency":"5001","title":"Tinted","preset":{}}"#)
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("431960/5002").path).get()
        #expect(item.kind == .scene)
        #expect(item.title == "Tinted")
        #expect(item.payload.path == scene.path)
        #expect(item.folder?.lastPathComponent == "5001")
    }
}

@Suite("Item resolution")
struct ItemResolutionTests {
    @Test func bareMediaFile() throws {
        let scratch = try Scratch()
        let file = try scratch.write("Loops/Night City.mp4", "x")
        let item = try ItemResolver.resolve(path: file.path).get()
        #expect(item.media.path == file.path)
        #expect(item.source.path == file.path)
        #expect(item.title == "Night City")
        #expect(!item.fromProject)
    }

    @Test func videoItemFolder() throws {
        let scratch = try Scratch()
        try scratch.write("1234567890/project.json", #"{"type":"video","file":"clip.webm","title":"Aurora"}"#)
        let media = try scratch.write("1234567890/clip.webm", "x")
        let folder = scratch.url.appendingPathComponent("1234567890")
        let item = try ItemResolver.resolve(path: folder.path).get()
        #expect(item.media.path == media.path)
        #expect(item.source.path == folder.path)
        #expect(item.title == "Aurora")
        #expect(item.fromProject)
    }

    @Test func trailingSlashAndDotSegmentsAreNormalized() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"video","file":"a.mp4"}"#)
        let media = try scratch.write("item/a.mp4", "x")
        let item = try ItemResolver.resolve(path: scratch.url.path + "/other/../item/").get()
        #expect(item.media.path == media.path)
        #expect(item.title == "item")  // no title in the project: the folder name
    }

    @Test func projectFileItselfNamesTheItem() throws {
        let scratch = try Scratch()
        let project = try scratch.write("item/project.json", #"{"type":"video","file":"a.mp4","title":"T"}"#)
        let media = try scratch.write("item/a.mp4", "x")
        let item = try ItemResolver.resolve(path: project.path).get()
        #expect(item.media.path == media.path)
        #expect(item.fromProject)
    }

    @Test func mediaInASubfolderWithWindowsSeparators() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"video","file":"media\\clip.mp4"}"#)
        let media = try scratch.write("item/media/clip.mp4", "x")
        #expect(try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get().media.path == media.path)
    }

    @Test(arguments: ["application"])
    func otherTypesAreRefusedByName(type: String) throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", "{\"type\":\"\(type)\",\"file\":\"scene.json\"}")
        let result = ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path)
        #expect(result == .failure(.unsupportedType(type)))
        #expect(ItemError.unsupportedType(type).description.contains("not supported"))
    }

    @Test func errorsAreExplicit() throws {
        let scratch = try Scratch()
        #expect(ItemResolver.resolve(path: "relative/a.mp4") == .failure(.notAbsolute("relative/a.mp4")))
        let missing = scratch.url.appendingPathComponent("nothing.mp4").path
        #expect(ItemResolver.resolve(path: missing) == .failure(.notFound(missing)))

        try FileManager.default.createDirectory(at: scratch.url.appendingPathComponent("empty"), withIntermediateDirectories: true)
        let empty = scratch.url.appendingPathComponent("empty").path
        #expect(ItemResolver.resolve(path: empty) == .failure(.projectMissing(empty)))

        try scratch.write("nofile/project.json", #"{"type":"video"}"#)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("nofile").path) == .failure(.missingFileField))

        try scratch.write("gone/project.json", #"{"type":"video","file":"gone.mp4"}"#)
        let gone = scratch.url.appendingPathComponent("gone")
        #expect(ItemResolver.resolve(path: gone.path) == .failure(.mediaMissing(gone.appendingPathComponent("gone.mp4").path)))

        try scratch.write("broken/project.json", "{")
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("broken").path) == .failure(.projectInvalid("not valid JSON")))
    }

    @Test func aFileOutsideTheItemFolderIsRefused() throws {
        let scratch = try Scratch()
        try scratch.write("secret.mp4", "x")
        try scratch.write("item/project.json", #"{"type":"video","file":"../secret.mp4"}"#)
        let item = scratch.url.appendingPathComponent("item").path
        #expect(ItemResolver.resolve(path: item) == .failure(.mediaOutsideItem("../secret.mp4")))

        try scratch.write("abs/project.json", "{\"type\":\"video\",\"file\":\"\(scratch.url.path)/secret.mp4\"}")
        let abs = scratch.url.appendingPathComponent("abs").path
        #expect(ItemResolver.resolve(path: abs) == .failure(.mediaOutsideItem("\(scratch.url.path)/secret.mp4")))
    }

    @Test func aSymbolicLinkLeavingTheItemFolderIsRefused() throws {
        let scratch = try Scratch()
        let outside = try scratch.write("outside.mp4", "x")
        try scratch.write("item/project.json", #"{"type":"video","file":"link.mp4"}"#)
        try FileManager.default.createSymbolicLink(at: scratch.url.appendingPathComponent("item/link.mp4"), withDestinationURL: outside)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path) == .failure(.mediaOutsideItem("link.mp4")))
    }

    // MARK: Review regressions

    @Test func aSymbolicLinkToAVideoFileIsAccepted() throws {
        let scratch = try Scratch()
        let target = try scratch.write("videos/real.mp4", "x")
        let link = scratch.url.appendingPathComponent("link-to-video.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let item = try ItemResolver.resolve(path: link.path).get()
        // The path that was asked for is kept: it names the wallpaper and is what gets restored.
        #expect(item.source.path == link.path)
        #expect(item.media.path == link.path)
        #expect(item.title == "link-to-video")
    }

    @Test func aDanglingSymbolicLinkIsNotFound() throws {
        let scratch = try Scratch()
        let link = scratch.url.appendingPathComponent("dangling.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.url.appendingPathComponent("gone.mp4"))
        #expect(ItemResolver.resolve(path: link.path) == .failure(.notFound(link.path)))
    }

    @Test func aNamedPipeIsRefusedAsBareFileAndAsItemMedia() throws {
        let scratch = try Scratch()
        let pipe = scratch.url.appendingPathComponent("pipe.mp4")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        #expect(ItemResolver.resolve(path: pipe.path) == .failure(.notARegularFile(pipe.path)))

        try scratch.write("item/project.json", #"{"type":"video","file":"loop.mp4"}"#)
        let media = scratch.url.appendingPathComponent("item/loop.mp4")
        #expect(mkfifo(media.path, 0o600) == 0)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path) == .failure(.notARegularFile(media.path)))

        // Also through a symbolic link inside the item folder.
        try scratch.write("linked/project.json", #"{"type":"video","file":"loop.mp4"}"#)
        let inner = scratch.url.appendingPathComponent("linked/pipe")
        #expect(mkfifo(inner.path, 0o600) == 0)
        let link = scratch.url.appendingPathComponent("linked/loop.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inner)
        #expect(ItemResolver.resolve(path: scratch.url.appendingPathComponent("linked").path) == .failure(.notARegularFile(link.path)))
    }

    @Test func aSymbolicLinkInsideTheItemFolderIsAccepted() throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"video","file":"link.mp4"}"#)
        let real = try scratch.write("item/media/real.mp4", "x")
        let link = scratch.url.appendingPathComponent("item/link.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get().media.path == link.path)
    }
}
