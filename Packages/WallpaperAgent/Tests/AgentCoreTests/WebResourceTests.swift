import Foundation
import Testing
@testable import AgentCore

@Suite("Web items: paths of requests")
struct WebPathTests {
    /// An item folder with a few files, a secret next to it, and links that lead out and stay in.
    private func item() throws -> (scratch: Scratch, root: URL) {
        let scratch = try Scratch()
        try scratch.write("item/index.html", "<html></html>")
        try scratch.write("item/js/app.js", "1")
        try scratch.write("item/media/My Clip (1).webm", "x")
        try scratch.write("item/%2e%2e", "an odd but harmless name")
        try scratch.write("secret.txt", "secret")
        try scratch.write("item-other/private.txt", "another item")
        let root = scratch.url.appendingPathComponent("item")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("out.txt"),
                                                   withDestinationURL: scratch.url.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("outdir"), withDestinationURL: scratch.url)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias.js"),
                                                   withDestinationURL: root.appendingPathComponent("js/app.js"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dangling"),
                                                   withDestinationURL: scratch.url.appendingPathComponent("nothing"))
        #expect(mkfifo(root.appendingPathComponent("pipe").path, 0o600) == 0)
        return (scratch, root)
    }

    /// The resolver answers with real paths (/private/var/...); the scratch folder is named
    /// through /var. Both spellings are brought to the same one before they are compared.
    private func found(_ path: String, in root: URL) throws -> String {
        try WebPathResolver.resolve(encodedPath: path, root: root).get().resolvingSymlinksInPath().path
    }

    @Test func filesInsideTheFolderAreFound() throws {
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        #expect(try found("/index.html", in: root) == root.appendingPathComponent("index.html").path)
        #expect(try found("/js/app.js", in: root) == root.appendingPathComponent("js/app.js").path)
        #expect(try found("/./js//app.js", in: root) == root.appendingPathComponent("js/app.js").path)
        #expect(try WebPathResolver.resolve(encodedPath: "/media/My%20Clip%20(1).webm", root: root).get().lastPathComponent == "My Clip (1).webm")
        // Windows separators, as some items write them.
        #expect(try found("/js%5Capp.js", in: root) == root.appendingPathComponent("js/app.js").path)
        // A link that stays inside the folder is followed; what is opened is its real path.
        #expect(try found("/alias.js", in: root) == root.appendingPathComponent("js/app.js").path)
    }

    @Test(arguments: [
        "/../secret.txt",
        "/js/../../secret.txt",
        "/%2e%2e/secret.txt",
        "/%2E%2E/secret.txt",
        "/.%2e/secret.txt",
        "/%2e%2e%2fsecret.txt",
        "/..%2fsecret.txt",
        "/..%5csecret.txt",
        "/js/..%2f..%2fsecret.txt",
        "/js%2f..%2f..%2fsecret.txt",
        "/..",
        "/../item-other/private.txt",
        "//etc/passwd",
        "/%2Fetc/passwd",
        "/%5Cetc%5Cpasswd",
        "/C:/Windows/win.ini",
        "/out.txt",
        "/outdir/secret.txt",
        "/outdir/item-other/private.txt",
        "/pipe",
    ])
    func nothingOutsideTheFolderCanBeNamed(path: String) throws {
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        guard case .failure(let error) = WebPathResolver.resolve(encodedPath: path, root: root) else {
            Issue.record("\(path) was resolved")
            return
        }
        guard case .forbidden = error else {
            Issue.record("\(path) gave \(error), expected a refusal")
            return
        }
        #expect(error.status == 403)
    }

    @Test(arguments: ["/", "/missing.html", "/js", "/js/", "/dangling", "/index.html/extra", "/%252e%252e/secret.txt"])
    func whatIsNotAFileIsNotFound(path: String) throws {
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        #expect(WebPathResolver.resolve(encodedPath: path, root: root) == .failure(.notFound))
    }

    @Test func aTwiceEncodedNameIsOnlyDecodedOnce() throws {
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        // "%252e%252e" is the file literally named "%2e%2e", not the parent folder.
        #expect(try WebPathResolver.resolve(encodedPath: "/%252e%252e", root: root).get().lastPathComponent == "%2e%2e")
    }

    @Test(arguments: ["/%zz", "/a%", "/%C3%28", "index.html", "", "/a%00b", "/line%0Abreak"])
    func brokenRequestsAreRefused(path: String) throws {
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        guard case .failure(let error) = WebPathResolver.resolve(encodedPath: path, root: root) else {
            Issue.record("\(path) was resolved")
            return
        }
        #expect(error != .notFound, "\(path) gave \(error)")
    }

    @Test func aFolderReachedThroughALinkIsStillTheSameFolder() throws {
        // /var and /tmp are links on macOS: the item folder itself may be named through one.
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        let alias = scratch.url.appendingPathComponent("alias-to-item")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        #expect(try found("/index.html", in: alias) == root.appendingPathComponent("index.html").path)
        guard case .failure(.forbidden) = WebPathResolver.resolve(encodedPath: "/out.txt", root: alias) else {
            Issue.record("a link out of the folder was followed")
            return
        }
    }

    @Test func onlyTheItemsOwnOriginIsAnswered() throws {
        let (scratch, root) = try item()
        defer { withExtendedLifetime(scratch) {} }
        let identity = WebItemIdentity(itemKey: "one", runtimeDirectory: scratch.url)
        let other = WebItemIdentity(itemKey: "two", runtimeDirectory: scratch.url)
        let own = try #require(identity.url(forRelativePath: ["js", "app.js"]))
        #expect(own.absoluteString == "dgitem://\(identity.host)/js/app.js")
        #expect(try WebPathResolver.resolve(url: own, identity: identity, root: root).get().lastPathComponent == "app.js")
        // The query and the fragment are not part of the file name.
        let withQuery = try #require(URL(string: own.absoluteString + "?v=3#top"))
        #expect(try WebPathResolver.resolve(url: withQuery, identity: identity, root: root).get().lastPathComponent == "app.js")

        let foreign = try #require(other.url(forRelativePath: ["js", "app.js"]))
        guard case .failure(.forbidden) = WebPathResolver.resolve(url: foreign, identity: identity, root: root) else {
            Issue.record("another origin was answered")
            return
        }
        for text in ["file:///etc/passwd", "http://\(identity.host)/index.html", "dgitem:///index.html"] {
            let url = try #require(URL(string: text))
            guard case .failure(.forbidden) = WebPathResolver.resolve(url: url, identity: identity, root: root) else {
                Issue.record("\(text) was answered")
                continue
            }
        }
        let escaping = try #require(URL(string: "dgitem://\(identity.host)/%2e%2e%2fsecret.txt"))
        guard case .failure(.forbidden) = WebPathResolver.resolve(url: escaping, identity: identity, root: root) else {
            Issue.record("an encoded parent path was answered")
            return
        }
    }
}

@Suite("Web items: origin and storage")
struct WebIdentityTests {
    @Test func theKeyComesFromWhereTheItemLies() throws {
        let scratch = try Scratch()
        let library = scratch.url.appendingPathComponent("library/items")
        try scratch.write("library/items/3141592653/project.json", "{}")
        try scratch.write("library/items/local-1b2c/project.json", "{}")
        try scratch.write("library/items/odd name!/project.json", "{}")
        try scratch.write("elsewhere/3141592653/project.json", "{}")

        let imported = WebItemIdentity.derive(folder: library.appendingPathComponent("3141592653"), libraryItems: library, runtimeDirectory: scratch.url)
        #expect(imported.itemKey == "3141592653")
        #expect(WebItemIdentity.derive(folder: library.appendingPathComponent("local-1b2c"), libraryItems: library,
                                       runtimeDirectory: scratch.url).itemKey == "local-1b2c")
        // A folder of the same name somewhere else is another wallpaper.
        let stray = WebItemIdentity.derive(folder: scratch.url.appendingPathComponent("elsewhere/3141592653"), libraryItems: library,
                                           runtimeDirectory: scratch.url)
        #expect(stray.itemKey.hasPrefix("path-"))
        #expect(stray.host != imported.host)
        #expect(stray.storeIdentifier != imported.storeIdentifier)
        // A name that is not a plain key is not used as one.
        #expect(WebItemIdentity.derive(folder: library.appendingPathComponent("odd name!"), libraryItems: library,
                                       runtimeDirectory: scratch.url).itemKey.hasPrefix("path-"))
        // Without a library every folder is known by its path.
        #expect(WebItemIdentity.derive(folder: library.appendingPathComponent("3141592653"), libraryItems: nil,
                                       runtimeDirectory: scratch.url).itemKey.hasPrefix("path-"))
    }

    @Test func theSameItemGetsTheSameOriginAndStoreEveryTime() throws {
        let scratch = try Scratch()
        try scratch.write("a/project.json", "{}")
        try scratch.write("b/project.json", "{}")
        let folder = scratch.url.appendingPathComponent("a")
        let first = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        let again = WebItemIdentity.derive(folder: URL(fileURLWithPath: folder.path + "/../a/"), libraryItems: nil, runtimeDirectory: scratch.url)
        #expect(first == again)
        // Through a link it is still the same folder.
        let link = scratch.url.appendingPathComponent("link-to-a")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(WebItemIdentity.derive(folder: link, libraryItems: nil, runtimeDirectory: scratch.url) == first)

        let other = WebItemIdentity.derive(folder: scratch.url.appendingPathComponent("b"), libraryItems: nil, runtimeDirectory: scratch.url)
        #expect(other.host != first.host)
        #expect(other.storeIdentifier != first.storeIdentifier)
    }

    @Test func anotherRunTimeDirectoryMeansAnotherStore() throws {
        let scratch = try Scratch()
        let real = WebItemIdentity(itemKey: "3141592653", runtimeDirectory: scratch.url.appendingPathComponent("real"))
        let throwAway = WebItemIdentity(itemKey: "3141592653", runtimeDirectory: scratch.url.appendingPathComponent("throw-away"))
        #expect(real.host == throwAway.host)
        #expect(real.storeIdentifier != throwAway.storeIdentifier)
    }

    @Test func theOriginIsAValidHostWhateverTheKeyIs() throws {
        let scratch = try Scratch()
        for key in ["3141592653", "stock-Some Folder (2)", "local-ÄÖ/..", ""] {
            let identity = WebItemIdentity(itemKey: key, runtimeDirectory: scratch.url)
            #expect(identity.host.count == 25)
            #expect(identity.host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            #expect(identity.origin == "dgitem://\(identity.host)")
            #expect(URL(string: identity.origin + "/index.html")?.host == identity.host)
        }
    }

    @Test func entryPagesBecomeURLsWithEscapedNames() throws {
        let scratch = try Scratch()
        let identity = WebItemIdentity(itemKey: "k", runtimeDirectory: scratch.url)
        let folder = scratch.url.appendingPathComponent("item")
        let components = try #require(WebItemIdentity.relativeComponents(of: folder.appendingPathComponent("my site/start page.html"), in: folder))
        #expect(components == ["my site", "start page.html"])
        let url = try #require(identity.url(forRelativePath: components))
        #expect(url.absoluteString == "dgitem://\(identity.host)/my%20site/start%20page.html")
        #expect(WebItemIdentity.relativeComponents(of: scratch.url.appendingPathComponent("outside.html"), in: folder) == nil)
        #expect(WebItemIdentity.relativeComponents(of: folder, in: folder) == nil)
    }
}

@Suite("Web items: content types and byte ranges")
struct WebContentTests {
    @Test(arguments: [
        ("index.html", "text/html; charset=utf-8"), ("INDEX.HTM", "text/html; charset=utf-8"),
        ("app.js", "text/javascript; charset=utf-8"), ("module.mjs", "text/javascript; charset=utf-8"),
        ("style.css", "text/css; charset=utf-8"), ("data.json", "application/json"),
        ("a.png", "image/png"), ("a.JPG", "image/jpeg"), ("a.jpeg", "image/jpeg"), ("a.gif", "image/gif"),
        ("a.webp", "image/webp"), ("a.svg", "image/svg+xml"), ("clip.mp4", "video/mp4"), ("clip.webm", "video/webm"),
        ("clip.ogv", "video/ogg"), ("song.mp3", "audio/mpeg"), ("song.ogg", "audio/ogg"), ("song.wav", "audio/wav"),
        ("f.woff", "font/woff"), ("f.woff2", "font/woff2"), ("f.ttf", "font/ttf"), ("f.otf", "font/otf"),
        ("lib.wasm", "application/wasm"), ("shader.frag", "text/plain; charset=utf-8"),
        ("unknown.xyz", "application/octet-stream"), ("noextension", "application/octet-stream"), ("archive.tar.gz", "application/octet-stream"),
    ])
    func contentTypeByExtension(name: String, type: String) {
        #expect(WebContentType.forFile(named: name) == type)
    }

    @Test(arguments: [
        (nil, WebRange.whole),
        ("bytes=0-99", .partial(offset: 0, length: 100)),
        ("bytes=0-0", .partial(offset: 0, length: 1)),
        ("bytes=100-", .partial(offset: 100, length: 900)),
        ("bytes=999-", .partial(offset: 999, length: 1)),
        ("bytes=-100", .partial(offset: 900, length: 100)),
        ("bytes=-5000", .partial(offset: 0, length: 1000)),
        ("bytes=500-5000", .partial(offset: 500, length: 500)),
        ("Bytes = 10-19".replacingOccurrences(of: " = ", with: "="), .partial(offset: 10, length: 10)),
        ("bytes= 10 - 19 ", .partial(offset: 10, length: 10)),
        ("bytes=1000-", .unsatisfiable),
        ("bytes=1000-2000", .unsatisfiable),
        ("bytes=-0", .unsatisfiable),
        ("bytes=5-2", .whole),
        ("bytes=0-10,20-30", .whole),
        ("bytes=abc-def", .whole),
        ("bytes=-", .whole),
        ("bytes=1e3-", .whole),
        ("bytes=99999999999999999999-", .whole),
        ("items=0-10", .whole),
        ("", .whole),
    ] as [(String?, WebRange)])
    func rangeOfAThousandBytes(header: String?, expected: WebRange) {
        #expect(WebRange.parse(header: header, size: 1000) == expected)
    }

    @Test func rangesOfAnEmptyFile() {
        #expect(WebRange.parse(header: "bytes=0-", size: 0) == .unsatisfiable)
        #expect(WebRange.parse(header: "bytes=-10", size: 0) == .unsatisfiable)
        #expect(WebRange.parse(header: nil, size: 0) == .whole)
    }

    @Test func theNetworkBlockNamesEveryNetworkScheme() throws {
        let rules = try #require(try JSONSerialization.jsonObject(with: Data(WebNetworkBlock.ruleListJSON.utf8)) as? [[String: Any]])
        let filters = rules.compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        #expect(filters == ["^https?://", "^wss?://"])
        #expect(rules.allSatisfy { ($0["action"] as? [String: Any])?["type"] as? String == "block" })
        // No condition narrows a rule: every resource type, every domain.
        #expect(rules.allSatisfy { ($0["trigger"] as? [String: Any])?.count == 1 })

        let policy = WebNetworkBlock.contentSecurityPolicy
        #expect(policy.hasPrefix("default-src 'self' dgitem: data: blob: 'unsafe-inline' 'unsafe-eval'"))
        #expect(policy.contains("form-action 'self' dgitem:"))
        for scheme in ["http:", "https:", "ws:", "wss:", "*"] {
            #expect(!policy.contains(scheme), "the policy allows \(scheme)")
        }
    }
}
