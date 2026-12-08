import Foundation
import Testing
@testable import AgentRenderers

/// `--remove-web-data` also removes the folders WebKit made for the stores, but only when they
/// are empty. Checked on folders in a scratch directory laid out like the real ones.
@Suite("Web data folders")
@MainActor
struct WebDataFolderTests {
    @Test func theFoldersWebKitMakesAreNamedDeepestFirst() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let temporary = URL(fileURLWithPath: "/private/var/folders/xx/T", isDirectory: true)
        let folders = WebDataStores.webKitFolders(processName: "driftglass-agent", home: home, temporary: temporary).map(\.path)
        #expect(folders == ["/Users/someone/Library/WebKit/driftglass-agent/WebsiteDataStore",
                            "/Users/someone/Library/WebKit/driftglass-agent",
                            "/private/var/folders/xx/T/driftglass-agent/WebKit/ModelElement",
                            "/private/var/folders/xx/T/driftglass-agent/WebKit",
                            "/private/var/folders/xx/T/driftglass-agent"])
    }

    @Test func onlyEmptyFoldersAreRemoved() throws {
        let scratch = try Scratch()
        let home = scratch.url.appendingPathComponent("home", isDirectory: true)
        let temporary = scratch.url.appendingPathComponent("tmp", isDirectory: true)
        let folders = WebDataStores.webKitFolders(processName: "agent", home: home, temporary: temporary)
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        // What the measured leftover looks like: every folder empty. Removed, deepest first.
        let removed = WebDataStores.removeEmptyFolders(folders)
        #expect(removed.map(\.path) == folders.map(\.path))
        for folder in folders { #expect(!FileManager.default.fileExists(atPath: folder.path)) }

        // A store that is still there (another run-time directory's) keeps its folders.
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try scratch.write("home/Library/WebKit/agent/WebsiteDataStore/0A3AD0AA/LocalStorage/x.sqlite3", "data")
        let second = WebDataStores.removeEmptyFolders(folders)
        #expect(second.map(\.path) == Array(folders.suffix(3)).map(\.path))
        #expect(FileManager.default.fileExists(atPath: home.path + "/Library/WebKit/agent/WebsiteDataStore/0A3AD0AA/LocalStorage/x.sqlite3"))
    }

    /// An index that is missing is "nothing recorded"; one that exists but does not read is a
    /// problem `--remove-web-data` must not take for "0 of 0" (increment 9).
    @Test func anIndexThatDoesNotReadIsAProblemAndAMissingOneIsNot() throws {
        let scratch = try Scratch()
        let index = scratch.url.appendingPathComponent("stores.json")
        #expect(WebDataStores.indexProblem(index: index) == nil)
        try scratch.write("stores.json", #"{"version":1,"stores":{"a":"0A3AD0AA-0000-4000-8000-000000000001"}}"#)
        #expect(WebDataStores.indexProblem(index: index) == nil)
        try scratch.write("stores.json", "not an index")
        #expect(WebDataStores.indexProblem(index: index) == "stores.json is not an index of web data stores")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        #expect(WebDataStores.indexProblem(index: index) != nil, "a folder in its place")
    }
}
