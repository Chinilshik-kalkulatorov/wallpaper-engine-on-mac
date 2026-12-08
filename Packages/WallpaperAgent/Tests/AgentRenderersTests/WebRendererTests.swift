import Foundation
import Testing
import WebKit
@testable import AgentCore
@testable import AgentRenderers

/// These tests load real pages in a WKWebView that is never put into a window: nothing appears on
/// screen. A page in such a view is "hidden" for WebKit, so animation frames do not run; scripts,
/// timers, loads and the property listener do.
///
/// One web view at a time (`.serialized`): each one starts WebKit helper processes.
@Suite("Web renderer", .serialized, .showsWindows)
@MainActor
struct WebRendererTests {
    // MARK: Helpers

    private func configuration(for item: ResolvedItem, scratch: Scratch, properties: PropertySet? = nil) throws -> WebRenderer.Configuration {
        let folder = try #require(item.folder)
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload, identity: identity,
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.size = CGSize(width: 800, height: 600)
        configuration.properties = (properties ?? PropertySet(item: item)).payload()
        return configuration
    }

    /// An item written for one test.
    private func item(in scratch: Scratch, name: String = "item", page: String, project: String = #"{"type":"web","file":"index.html"}"#,
                      files: [String: Data] = [:]) throws -> ResolvedItem {
        try scratch.write("\(name)/project.json", project)
        try scratch.write("\(name)/index.html", page)
        for (path, data) in files { try scratch.write("\(name)/\(path)", data) }
        return try ItemResolver.resolve(path: scratch.url.appendingPathComponent(name).path).get()
    }

    private func waitUntil(timeout: TimeInterval = 15, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await condition()
    }

    /// Evaluates an expression in the page and decodes its JSON text.
    private func read(_ renderer: WebRenderer, _ expression: String) async -> Any? {
        guard let text = await renderer.evaluateForTesting("JSON.stringify(\(expression))"),
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return nil }
        return value is NSNull ? nil : value
    }

    /// Runs the body of an async function in the page and returns what it resolves to.
    private func run(_ renderer: WebRenderer, _ body: String, timeout: TimeInterval = 15) async -> Any? {
        let token = "r\(UInt32.random(in: 0..<UInt32.max))"
        let script = """
        (function () {
          window.__results = window.__results || {};
          (async function () { \(body) })().then(
            function (value) { window.__results['\(token)'] = { value: value === undefined ? null : value }; },
            function (error) { window.__results['\(token)'] = { error: String(error) }; });
          return 'started';
        })()
        """
        _ = await renderer.evaluateForTesting(script)
        var outcome: [String: Any]?
        _ = await waitUntil(timeout: timeout) {
            outcome = await self.read(renderer, "window.__results && window.__results['\(token)'] || null") as? [String: Any]
            return outcome != nil
        }
        if let error = outcome?["error"] { return ["error": error] }
        let value = outcome?["value"]
        return value is NSNull ? nil : value
    }

    private let plainPage = "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>plain</body></html>"

    // MARK: The Wallpaper Engine listener

    @Test func everyPropertyIsHandedOverOnceWhenThePageHasLoaded() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.userCalls.length") as? Int ?? 0) >= 1 })

        let seen = try #require(await read(renderer, "driftglassTest") as? [String: Any])
        let calls = try #require(seen["userCalls"] as? [[String]])
        #expect(calls == [["schemecolor", "dotcolor", "speed", "count", "trails", "shape", "quality", "caption", "followpointer", "details", "backdrop"]])
        let values = try #require(seen["values"] as? [String: Any])
        let types = try #require(seen["types"] as? [String: String])
        #expect(values["schemecolor"] as? String == "0.05 0.08 0.16")
        #expect(values["speed"] as? Double == 2)
        #expect(values["count"] as? Int == 60)
        #expect(values["trails"] as? Bool == true)
        #expect(values["shape"] as? String == "circle")
        #expect(values["quality"] as? Int == 2)
        #expect(values["caption"] as? String == "Driftglass")
        #expect(types["schemecolor"] == "string")
        #expect(types["speed"] == "number")
        #expect(types["trails"] == "boolean")
        #expect(types["shape"] == "string")
        #expect(types["quality"] == "number")
        #expect(types["caption"] == "string")
        // A heading has no value; a file property hands over its default.
        #expect(types["details"] == "undefined")
        #expect(values["backdrop"] as? String == "")
        // The frame rate of the general properties.
        #expect(seen["generalCalls"] as? Int == 1)
        #expect(seen["fps"] as? Int == 30)

        await renderer.refreshStatus(limit: 2)
        let web = try #require(renderer.status.web)
        #expect(renderer.status.kind == "web")
        #expect(renderer.status.health == "ok")
        #expect(web.loaded)
        #expect(web.origin == "dgitem://\(web.origin.dropFirst("dgitem://".count))")
        #expect(web.origin.hasPrefix("dgitem://item-"))
        #expect(web.entry == "index.html")
        #expect(web.dataStore == nil)
        #expect(web.announcedFrameRate == 30)
        #expect(web.api.applyUserProperties)
        #expect(web.api.applyGeneralProperties)
        #expect(web.api.setPaused)
        #expect(web.api.propertiesDelivered)
        #expect(web.api.userPropertyCalls == 1)
        #expect(web.api.requestedUnsupported.isEmpty)
        #expect(!web.network.allowed)
        #expect(web.network.blockedRequests == 0)
        // Never in a window, so WebKit holds the page as hidden.
        #expect(web.visibility == "hidden")
    }

    @Test func overridesGivenWithTheWallpaperArriveWithTheFirstCall() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        var properties = PropertySet(item: item)
        _ = try properties.apply(["speed": .number(7.5), "trails": .bool(false), "shape": .string("triangle"), "quality": .string("3"),
                                  "dotcolor": .string("1 0.5 0"), "caption": .string("Zeile \"zwei\" </script> \u{2028} ünïcode")], replacing: true).get()
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch, properties: properties))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.userCalls.length") as? Int ?? 0) >= 1 })
        let values = try #require(await read(renderer, "driftglassTest.values") as? [String: Any])
        let types = try #require(await read(renderer, "driftglassTest.types") as? [String: String])
        #expect(values["speed"] as? Double == 7.5)
        #expect(values["trails"] as? Bool == false)
        #expect(values["shape"] as? String == "triangle")
        #expect(values["quality"] as? Int == 3)
        #expect(types["quality"] == "number")
        #expect(values["dotcolor"] as? String == "1 0.5 0")
        #expect(values["caption"] as? String == "Zeile \"zwei\" </script> \u{2028} ünïcode")
        // Untouched ones keep the default.
        #expect(values["count"] as? Int == 60)
    }

    @Test func aChangeHandsOverOnlyWhatChanged() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        var properties = PropertySet(item: item)
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.userCalls.length") as? Int ?? 0) >= 1 })

        let changed = try properties.apply(["speed": .number(9), "shape": .string("square"), "count": .number(60)], replacing: false).get()
        #expect(changed == ["speed", "shape"])  // count already had that value
        try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        let calls = try #require(await read(renderer, "driftglassTest.userCalls") as? [[String]])
        #expect(calls.count == 2)
        #expect(calls.last == ["speed", "shape"])
        let values = try #require(await read(renderer, "driftglassTest.values") as? [String: Any])
        #expect(values["speed"] as? Int == 9)
        #expect(values["shape"] as? String == "square")
        // The general properties are not sent again with a change.
        #expect(await read(renderer, "driftglassTest.generalCalls") as? Int == 1)
        #expect(renderer.status.web?.api.userPropertyCalls == 2)

        // Nothing changed: nothing is sent.
        try await renderer.applyProperties(changed: properties.payload(names: []), all: properties.payload())
        #expect(await read(renderer, "driftglassTest.userCalls.length") as? Int == 2)
    }

    @Test func aPageWithoutAListenerIsShownAndSaysSo() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage,
                            project: #"{"type":"web","file":"index.html","general":{"properties":{"speed":{"type":"slider","value":1,"min":0,"max":5}}}}"#)
        var properties = PropertySet(item: item)
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        await renderer.refreshStatus(limit: 2)
        let api = try #require(renderer.status.web?.api)
        #expect(!api.applyUserProperties)
        #expect(!api.applyGeneralProperties)
        #expect(!api.setPaused)
        #expect(!api.propertiesDelivered)
        #expect(api.userPropertyCalls == 0)

        // A change cannot reach such a page, and that is an error, not a silent success.
        let changed = try properties.apply(["speed": .number(3)], replacing: false).get()
        await #expect(throws: RendererError.self) {
            try await renderer.applyProperties(changed: properties.payload(names: changed), all: properties.payload())
        }
        // Pause and resume work without the callback.
        renderer.resume()
        #expect(renderer.isAdvancing)
        renderer.pause(keepPicture: false)
        #expect(!renderer.isAdvancing)
    }

    @Test func aListenerCreatedShortlyAfterTheLoadIsStillServed() async throws {
        let scratch = try Scratch()
        let page = """
        <!doctype html><html><body><script>
        window.seen = { calls: 0, general: 0, value: null };
        setTimeout(function () {
          window.wallpaperPropertyListener = {
            applyUserProperties: function (p) { seen.calls += 1; if (p.speed) { seen.value = p.speed.value; } },
            applyGeneralProperties: function (p) { seen.general += 1; }
          };
        }, 700);
        </script></body></html>
        """
        let item = try item(in: scratch, page: page,
                            project: #"{"type":"web","file":"index.html","general":{"properties":{"speed":{"type":"slider","value":1,"min":0,"max":5}}}}"#)
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(renderer.status.web?.api.propertiesDelivered == false)
        #expect(await waitUntil { renderer.status.web?.api.propertiesDelivered == true })
        let seen = try #require(await read(renderer, "seen") as? [String: Any])
        #expect(seen["calls"] as? Int == 1)
        #expect(seen["general"] as? Int == 1)
        #expect(seen["value"] as? Int == 1)
    }

    @Test func aListenerThatThrowsDoesNotStopTheOtherCallback() async throws {
        let scratch = try Scratch()
        let page = """
        <!doctype html><html><body><script>
        window.seen = { general: 0 };
        window.wallpaperPropertyListener = {
          applyUserProperties: function (p) { throw new Error('broken wallpaper'); },
          applyGeneralProperties: function (p) { seen.general += 1; }
        };
        </script></body></html>
        """
        let item = try item(in: scratch, page: page)
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(await waitUntil { renderer.status.web?.api.propertiesDelivered == true })
        #expect(await read(renderer, "seen.general") as? Int == 1)
        #expect(renderer.status.web?.api.userPropertyCalls == 0)
    }

    // MARK: Pause, pointer

    @Test func pauseAndResumeReachThePage() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        // Loaded, and held until the session says otherwise.
        #expect(!renderer.isAdvancing)
        #expect(renderer.status.web?.paused == true)

        renderer.resume()
        #expect(renderer.isAdvancing)
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pausedCalls") as? [Bool]) == [false] })
        renderer.pause(keepPicture: true)
        #expect(!renderer.isAdvancing)
        #expect(renderer.status.web?.paused == true)
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pausedCalls") as? [Bool]) == [false, true] })
        renderer.resume()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pausedCalls") as? [Bool]) == [false, true, false] })
        #expect(renderer.isAdvancing)
        #expect(renderer.position > 0)
        #expect(renderer.loopCount == 0)
    }

    @Test func theCursorArrivesAsMouseMoveEventsWhilePlaying() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(renderer.wantsPointer)

        // Held: nothing is forwarded.
        renderer.pointerMoved(to: CGPoint(x: 10, y: 10))
        renderer.resume()
        renderer.pointerMoved(to: CGPoint(x: 120, y: 45.5))
        renderer.pointerMoved(to: CGPoint(x: 120, y: 45.5))  // the same place again is no movement
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pointer.count") as? Int) == 1 })
        renderer.pointerMoved(to: CGPoint(x: 300, y: 200))
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pointer.count") as? Int) == 2 })
        let pointer = try #require(await read(renderer, "driftglassTest.pointer") as? [String: Any])
        #expect(pointer["x"] as? Int == 300)
        #expect(pointer["y"] as? Int == 200)
        // Made by a script, and the page can tell.
        #expect(pointer["trusted"] as? Bool == false)
        #expect(renderer.status.web?.pointerEvents == 2)

        renderer.pause(keepPicture: false)
        renderer.pointerMoved(to: CGPoint(x: 1, y: 1))
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(await read(renderer, "driftglassTest.pointer.count") as? Int == 2)

        // Positions that come faster than the page takes them: it gets the newest, not each one.
        renderer.resume()
        for step in 1...20 { renderer.pointerMoved(to: CGPoint(x: 300 + Double(step) * 10, y: 210)) }
        #expect(await waitUntil { ((await self.read(renderer, "driftglassTest.pointer") as? [String: Any])?["x"] as? Int) == 500 })
        let count = try #require(await read(renderer, "driftglassTest.pointer.count") as? Int)
        #expect(count > 2 && count <= 22, "\(count)")
        #expect(renderer.status.web?.pointerEvents == 22, "the positions sent")
    }

    /// The agent's questions travel as answers to the page's own request for work, and WebKit
    /// does not wake a web content process for an answer: the process of a page nobody sees is
    /// suspended after a few idle seconds (measured: a question asked after 7 s got no answer
    /// within 2 s, three times in a row). Every hand-over is therefore followed by a request
    /// that does wake the process (`WebCourier.wake`). Without it a held page would miss its
    /// health checks and be rebuilt as hung.
    @Test func aPageThatWasLeftAloneForSecondsStillAnswers() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage)
        var configuration = try configuration(for: item, scratch: scratch)
        configuration.healthLimit = 2
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        renderer.pause(keepPicture: false)
        // Nothing is asked of the page and nothing is evaluated in it meanwhile.
        try await Task.sleep(nanoseconds: 7_000_000_000)
        let began = Date()
        await renderer.checkHealth()
        #expect(renderer.status.health == "ok", "the health check of a page that was left alone for 7 s")
        #expect(await renderer.askForTesting(.readPage, limit: 2).contains("\"visibility\""))
        #expect(Date().timeIntervalSince(began) < 1.5, "answered at once: \(Date().timeIntervalSince(began)) s")
        await renderer.checkHealth()
        #expect(renderer.status.health == "ok" && renderer.failure == nil)
    }

    // MARK: Files

    @Test func filesAreServedWithTypesRangesAndRefusals() async throws {
        let scratch = try Scratch()
        // 1,300,000 bytes: more than two pieces of the scheme handler.
        var big = Data(count: 1_300_000)
        for index in big.indices { big[index] = UInt8(truncatingIfNeeded: index &* 31 &+ (index >> 8)) }
        let item = try item(in: scratch, page: plainPage, files: [
            "data/big.bin": big, "js/app.js": Data("window.loaded = 1;".utf8), "css/a.css": Data("body{}".utf8),
            "data/a.json": Data("{\"a\":1}".utf8), "img/My Picture (1).png": Data([0x89, 0x50, 0x4E, 0x47]), "empty.txt": Data(),
            "files/small.txt": Data("small".utf8),
        ])
        try scratch.write("secret.txt", "secret")
        let folder = try #require(item.folder)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("out.txt"),
                                                   withDestinationURL: scratch.url.appendingPathComponent("secret.txt"))
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()

        let helper = """
        async function get(path, options) {
          try {
            const response = await fetch(path, options || {});
            const bytes = new Uint8Array(await response.arrayBuffer());
            let sum = 0; for (const b of bytes) { sum = (sum + b) % 1000000007; }
            return { status: response.status, type: response.headers.get('Content-Type'), range: response.headers.get('Content-Range'),
                     length: bytes.length, sum: sum, first: bytes.length ? bytes[0] : null,
                     text: bytes.length < 200 ? new TextDecoder().decode(bytes) : null };
          } catch (error) { return { failed: String(error) }; }
        }
        """
        func get(_ path: String, _ options: String = "{}") async -> [String: Any] {
            (await run(renderer, "\(helper) return await get(\(path), \(options));") as? [String: Any]) ?? [:]
        }
        func sum(_ data: Data) -> Int { data.reduce(0) { ($0 + Int($1)) % 1_000_000_007 } }

        // The whole file, in several pieces.
        let whole = await get("'data/big.bin'")
        #expect(whole["status"] as? Int == 200)
        #expect(whole["length"] as? Int == big.count)
        #expect(whole["sum"] as? Int == sum(big))
        #expect(whole["type"] as? String == "application/octet-stream")

        // Byte ranges, as a media element asks for them.
        let middle = await get("'data/big.bin'", "{ headers: { Range: 'bytes=600000-600999' } }")
        #expect(middle["status"] as? Int == 206)
        #expect(middle["length"] as? Int == 1000)
        #expect(middle["range"] as? String == "bytes 600000-600999/1300000")
        #expect(middle["sum"] as? Int == sum(big.subdata(in: 600_000..<601_000)))
        let tail = await get("'data/big.bin'", "{ headers: { Range: 'bytes=-5' } }")
        #expect(tail["status"] as? Int == 206)
        #expect(tail["range"] as? String == "bytes 1299995-1299999/1300000")
        #expect(tail["sum"] as? Int == sum(big.suffix(5)))
        let open = await get("'data/big.bin'", "{ headers: { Range: 'bytes=1299990-' } }")
        #expect(open["length"] as? Int == 10)
        let beyond = await get("'data/big.bin'", "{ headers: { Range: 'bytes=1300000-' } }")
        #expect(beyond["status"] as? Int == 416)
        #expect(beyond["range"] as? String == "bytes */1300000")

        // Content types.
        #expect((await get("'js/app.js'"))["type"] as? String == "text/javascript; charset=utf-8")
        #expect((await get("'css/a.css'"))["type"] as? String == "text/css; charset=utf-8")
        #expect((await get("'data/a.json?v=2#x'"))["text"] as? String == "{\"a\":1}")
        #expect((await get("'img/My%20Picture%20(1).png'"))["type"] as? String == "image/png")
        #expect((await get("'index.html'"))["type"] as? String == "text/html; charset=utf-8")
        let empty = await get("'empty.txt'")
        #expect(empty["status"] as? Int == 200)
        #expect(empty["length"] as? Int == 0)

        // What is not there, and what must not be reached.
        #expect((await get("'missing.js'"))["status"] as? Int == 404)
        #expect((await get("'data/'"))["status"] as? Int == 404)
        // The engine folds "../" itself, so this asks for /secret.txt of the item: not found.
        #expect((await get("'../secret.txt'"))["status"] as? Int == 404)
        for path in ["'%2e%2e%2fsecret.txt'", "'data/..%2f..%2fsecret.txt'", "'..%5csecret.txt'", "'out.txt'", "'%2Fetc%2Fpasswd'"] {
            let answer = await get(path)
            #expect(answer["status"] as? Int == 403, "\(path): \(answer)")
            #expect((answer["text"] as? String)?.contains("secret") != true || (answer["text"] as? String)?.hasPrefix("refused") == true)
        }
        // Writing is not offered.
        #expect((await get("'data/a.json'", "{ method: 'POST', body: 'x' }"))["status"] as? Int == 405)
        // Another origin of the same scheme is not answered from this folder, and files are out of reach.
        for path in ["'dgitem://item-00000000000000000000/index.html'", "'file:///etc/hosts'", "'file://\(scratch.url.path)/secret.txt'"] {
            let answer = await get(path)
            #expect(answer["failed"] != nil || (answer["status"] as? Int ?? 0) >= 400, "\(path): \(answer)")
        }
        let served = renderer.servedRequests
        #expect(served.answered >= 11)
        #expect(served.refused >= 9)

        // Every request is counted once, as answered or as unanswered, also a range behind the
        // end of a file under files/ (review of increment 11: that one was counted under files/
        // only, so `underFilesUnanswered` could pass `unanswered`).
        let before = renderer.fileCounts
        let behind = await get("'files/small.txt'", "{ headers: { Range: 'bytes=100-' } }")
        #expect(behind["status"] as? Int == 416 && behind["range"] as? String == "bytes */5")
        let within = await get("'files/small.txt'", "{ headers: { Range: 'bytes=1-2' } }")
        #expect(within["status"] as? Int == 206 && within["text"] as? String == "ma")
        let after = renderer.fileCounts
        #expect(after.answered == before.answered + 1 && after.unanswered == before.unanswered + 1, "\(before) \(after)")
        #expect(after.underFiles == before.underFiles + 2 && after.underFilesUnanswered == before.underFilesUnanswered + 1, "\(before) \(after)")
        #expect(after.underFilesUnanswered <= after.unanswered)
    }

    @Test func aMissingEntryPageIsAnErrorNotAnEmptyWallpaper() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage)
        try FileManager.default.removeItem(at: item.payload)
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        do {
            _ = try await renderer.prepare()
            Issue.record("a wallpaper without its page was loaded")
        } catch let error as RendererError {
            #expect(error.description.contains("does not exist"))
        }
        #expect(!renderer.isAdvancing)
    }

    @Test func tearingDownDuringTheLoadEndsIt() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        let loading = Task { @MainActor in
            do {
                _ = try await renderer.prepare()
                return "loaded"
            } catch {
                return "\(error)"
            }
        }
        renderer.teardown()
        renderer.teardown()  // twice is fine
        let outcome = await loading.value
        #expect(outcome.contains("replaced"), "\(outcome)")
        #expect(!renderer.isAdvancing)
    }

    // MARK: Refusals

    @Test func locationCaptureWindowsAndDownloadsAreRefused() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage, files: ["archive.bin": Data(repeating: 7, count: 64), "other.html": Data("<p>other</p>".utf8)])
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()

        // Location: answered with "permission denied" by the page-side refusal, in the page and in a new frame.
        let location = await run(renderer, """
        function ask(geolocation) {
          return new Promise(function (resolve) {
            geolocation.getCurrentPosition(function () { resolve('position'); }, function (error) { resolve('denied ' + error.code); });
            setTimeout(function () { resolve('no answer'); }, 3000);
          });
        }
        const frame = document.createElement('iframe'); document.body.appendChild(frame);
        return [await ask(navigator.geolocation), await ask(frame.contentWindow.navigator.geolocation)];
        """) as? [String]
        #expect(location == ["denied 1", "denied 1"])

        // Camera and microphone.
        let capture = await run(renderer, """
        if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) { return 'no interface'; }
        try { await navigator.mediaDevices.getUserMedia({ audio: true, video: true }); return 'granted'; }
        catch (error) { return 'refused ' + error.name; }
        """) as? String
        #expect(capture == "no interface" || capture?.hasPrefix("refused") == true, "\(capture ?? "nil")")

        // New windows.
        #expect(await run(renderer, "return String(window.open('other.html'));") as? String == "null")
        #expect(await run(renderer, "return String(window.open('https://example.invalid/'));") as? String == "null")

        // Peer connections are gone while the network is off, also in a new frame.
        #expect(await run(renderer, """
        const frame = document.createElement('iframe'); document.body.appendChild(frame);
        return [typeof window.RTCPeerConnection, typeof window.webkitRTCPeerConnection, typeof frame.contentWindow.RTCPeerConnection].join(' ');
        """) as? String == "undefined undefined undefined")

        // A file the engine cannot show would be a download: refused, the page stays.
        _ = await renderer.evaluateForTesting("location.href = 'archive.bin'; 'asked'")
        // A link that asks for a download.
        _ = await renderer.evaluateForTesting("(function () { var a = document.createElement('a'); a.href = 'other.html'; a.download = 'x.html'; document.body.appendChild(a); a.click(); return 'asked'; })()")
        // Other applications must not be started from a wallpaper.
        _ = await renderer.evaluateForTesting("location.href = 'mailto:someone@example.invalid'; 'asked'")
        _ = await renderer.evaluateForTesting("location.href = 'steam://run/431960'; 'asked'")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect((await renderer.evaluateForTesting("location.href"))?.hasSuffix("/index.html") == true)
        #expect(await renderer.evaluateForTesting("document.body.firstChild.textContent") == "plain")
        await renderer.refreshStatus(limit: 2)
        let network = try #require(renderer.status.web?.network)
        #expect(network.refusedNavigations >= 4, "\(network)")
        #expect(network.refusedHosts.contains { $0.host == "steam:" || $0.host == "run" })

        // The page itself may move inside its own item.
        _ = await renderer.evaluateForTesting("location.href = 'other.html'; 'asked'")
        #expect(await waitUntil { (await renderer.evaluateForTesting("location.pathname")) == "/other.html" })
    }

    // MARK: Health

    @Test func aPageThatHangsIsReportedAndThenFailed() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage)
        var configuration = try configuration(for: item, scratch: scratch)
        configuration.healthLimit = 1
        let renderer = WebRenderer(configuration: configuration)
        _ = try await renderer.prepare()
        renderer.resume()
        await renderer.checkHealth()
        #expect(renderer.status.health == "ok")
        #expect(renderer.failure == nil)

        // The page spins for six seconds and answers nothing meanwhile.
        _ = await renderer.evaluateForTesting("setTimeout(function () { var end = Date.now() + 6000; while (Date.now() < end) {} }, 0); 'spinning'")
        try await Task.sleep(nanoseconds: 300_000_000)
        await renderer.checkHealth()
        #expect(renderer.status.health == "unresponsive")
        #expect(renderer.failure == nil)
        await renderer.checkHealth()
        #expect(renderer.status.health == "failed")
        #expect(renderer.failure?.contains("stopped answering") == true)
        #expect(!renderer.isAdvancing)
        renderer.teardown()
    }

    @Test func helperProcessesAreFoundByName() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        var processes: [RendererProcess] = []
        #expect(await waitUntil(timeout: 10) {
            await renderer.refreshStatus(limit: 1)
            processes = renderer.status.processes
            return processes.contains { $0.role == "web-content" }
        })
        // The page's own process was told apart when it loaded, and it is one of them.
        let own = try #require(renderer.status.web?.contentProcess, "the page's web content process was not found")
        #expect(processes.contains { $0.role == "web-content" && $0.pid == own })
        let content = try #require(processes.first { $0.role == "web-content" && $0.pid == own })
        #expect(content.pid > 1)
        #expect(content.pid != getpid())
        #expect(content.footprintBytes > 1_000_000)
        #expect(content.cpuSeconds > 0)
        #expect(content.cpuSeconds < 600)
        #expect(content.attribution == "launch-services-name")
        #expect(processes.contains { $0.role == "networking" })
    }

    // MARK: Pages that hang, and work that goes on while held

    /// Makes the page's main thread spin. Bounded, so that a test that fails does not leave a
    /// process spinning for good.
    private func spin(_ renderer: WebRenderer, seconds: Int) async {
        _ = await renderer.evaluateForTesting("setTimeout(function () { var end = Date.now() + \(seconds * 1000); while (Date.now() < end) {} }, 0); 'spinning'")
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    @Test func aPageThatHangsHasItsProcessEndedWithItsRenderer() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage)
        var configuration = try configuration(for: item, scratch: scratch)
        configuration.healthLimit = 1
        let renderer = WebRenderer(configuration: configuration)
        _ = try await renderer.prepare()
        renderer.resume()
        let own = try #require(renderer.contentProcessForTesting, "the page's web content process was not found")
        await spin(renderer, seconds: 40)
        await renderer.checkHealth()
        await renderer.checkHealth()
        #expect(renderer.status.health == "failed")
        #expect(WebKitProcesses.isRunning(own))
        renderer.teardown()
        // WebKit alone would keep it spinning for the rest of the 40 s (measured by the review).
        #expect(await waitUntil(timeout: 3) { !WebKitProcesses.isRunning(own) }, "the hung page's process still runs after teardown")
    }

    @Test func aBusyPageNobodyCheckedIsEndedAfterTeardownAndLetsGoOfItsView() async throws {
        let scratch = try Scratch()
        let item = try item(in: scratch, page: plainPage)
        var configuration = try configuration(for: item, scratch: scratch)
        configuration.healthLimit = 30
        var renderer: WebRenderer? = WebRenderer(configuration: configuration)
        _ = try await renderer?.prepare()
        renderer?.resume()
        let own = try #require(renderer?.contentProcessForTesting, "the page's web content process was not found")
        weak let view = renderer?.webViewForTesting
        weak let gone = renderer
        await spin(try #require(renderer), seconds: 40)

        // A health check waits for the page (30 s limit). Teardown must end the wait at once.
        let began = Date()
        let checking = Task { @MainActor [renderer] in await renderer?.checkHealth() }
        try await Task.sleep(nanoseconds: 300_000_000)
        renderer?.teardown()
        await checking.value
        #expect(Date().timeIntervalSince(began) < 3, "a waiting health check held on after teardown")
        renderer = nil
        // Nothing that waited for the page keeps the web view (or the renderer) alive.
        #expect(await waitUntil(timeout: 3) { view == nil && gone == nil }, "the web view was not released after teardown")
        // The page was never found hung, so its process is ended once it is seen to keep working
        // (in one of up to five spans of 2 s, after the first 2 s: at most 12 s after teardown).
        let cpuAtRelease = WebKitProcesses.cpuSeconds(of: own) ?? 0, released = Date()
        let ended = await waitUntil(timeout: 15) { !WebKitProcesses.isRunning(own) }
        if !ended {
            let share = ((WebKitProcesses.cpuSeconds(of: own) ?? cpuAtRelease) - cpuAtRelease) / Date().timeIntervalSince(released)
            print("MEASURE the busy page's process used \(String(format: "%.2f", share)) of a core since its view was released; \(MachineLoad.summary())")
        }
        #expect(ended, "the busy page's process still runs after teardown")
    }

    /// A worker of the item that works 6 ms of every 10 ms.
    private let busyWorker = "setInterval(function () { var end = Date.now() + 6; while (Date.now() < end) {} }, 10);"

    @Test func workAPageKeepsDoingWhileHeldIsMeasured() async throws {
        let scratch = try Scratch()
        let page = "<!doctype html><html><body><script>window.worker = new Worker('w.js');</script></body></html>"
        let item = try item(in: scratch, page: page, files: ["w.js": Data(busyWorker.utf8)])
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        #expect(renderer.contentProcessForTesting != nil, "the page's web content process was not found")
        renderer.resume()
        #expect(renderer.status.held == nil)
        try await Task.sleep(nanoseconds: 500_000_000)
        renderer.pause(keepPicture: false)
        // WebKit suspends the process of a page nobody sees, worker included, about half a
        // second into the hold (next test), unless something keeps it awake. A script that is
        // evaluated in the page does: the agent did that with every question it had until the
        // review of the finishing round (which is how the review of increment 2 came to measure
        // 83 ticks/s and 48 % of a core from this worker while held). The agent evaluates
        // nothing any more, so the test does it here, to have a held page whose process works.
        let awake = Task { @MainActor in
            while !Task.isCancelled {
                _ = await renderer.evaluateForTesting("0")
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        awake.cancel()
        let held = try #require(renderer.status.held)
        print("HELD worker page, its process kept awake: \(String(format: "%.2f", held.cpuSeconds ?? -1)) s of CPU in \(String(format: "%.2f", held.seconds)) s held")
        #expect(held.seconds >= 3)
        #expect(!held.keepsPicture)
        #expect((held.cpuSeconds ?? 0) > 0.2 * held.seconds)
        #expect(HeldBudget.exceeded(held, grace: 2))
        renderer.resume()
        #expect(renderer.status.held == nil)
    }

    /// What the same page costs when the agent holds it and asks it nothing: WebKit suspends its
    /// process, and the worker with it (measured on 2026-11-28: 0.35 s of CPU in the first 3 s
    /// of the hold, 0.01 s in the next 6 s). Nothing the agent sends is a user gesture any
    /// more, so nothing of the agent's keeps it awake; a question wakes it for the answer.
    @Test func aHeldPageThatIsAskedNothingIsLeftSuspendedByWebKit() async throws {
        let scratch = try Scratch()
        // With a listener, so that the properties are handed over at once and nothing is asked again.
        let page = "<!doctype html><html><body><script>window.worker = new Worker('w.js');"
            + "window.wallpaperPropertyListener = { applyUserProperties: function () {} };</script></body></html>"
        let item = try item(in: scratch, page: page, files: ["w.js": Data(busyWorker.utf8)])
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        try await Task.sleep(nanoseconds: 500_000_000)
        renderer.pause(keepPicture: false)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let early = try #require(renderer.status.held?.cpuSeconds, "the page's process is known")
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let late = try #require(renderer.status.held?.cpuSeconds)
        print("HELD worker page, asked nothing: \(String(format: "%.2f", early)) s of CPU in the first 3 s of the hold, \(String(format: "%.2f", late - early)) s in the next 3 s")
        #expect(late - early < 0.3, "a worker that works 60 % of the time would have used 1.8 s")
        // It answers all the same, and goes on when the hold ends.
        await renderer.checkHealth()
        #expect(renderer.status.health == "ok")
        renderer.resume()
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(renderer.isAdvancing && renderer.failure == nil)
    }

    @Test func aQuietPageStaysWithinTheBudgetWhileHeld() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        try await Task.sleep(nanoseconds: 500_000_000)
        renderer.pause(keepPicture: false)
        try await Task.sleep(nanoseconds: 4_000_000_000)
        let held = try #require(renderer.status.held)
        print("HELD canvas page: \(String(format: "%.3f", held.cpuSeconds ?? -1)) s of CPU in \(String(format: "%.2f", held.seconds)) s held")
        let cpu = try #require(held.cpuSeconds, "no CPU figure: the page's process was not found")
        #expect(cpu < HeldBudget.cpuShare * held.seconds)
        #expect(!HeldBudget.exceeded(held, grace: 2))
    }

    @Test func aPictureIsKeptOnlyWhileItCanBeSeen() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("canvas-properties")
        let renderer = WebRenderer(configuration: try configuration(for: item, scratch: scratch))
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pausedCalls") as? [Bool]) == [false] })

        // Held while nobody can see it: no picture.
        renderer.pause(keepPicture: false)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(!renderer.showsPicture)
        #expect(renderer.status.held?.keepsPicture == false)
        // The owner's pause becomes visible: the picture is taken now.
        renderer.pause(keepPicture: true)
        #expect(await waitUntil(timeout: 5) { renderer.showsPicture }, "no picture was taken when it became visible")
        #expect(renderer.status.held?.keepsPicture == true)
        // Covered again: the picture is dropped.
        renderer.pause(keepPicture: false)
        #expect(!renderer.showsPicture)
        // The page was told about the pause once, not once per change of the picture.
        #expect(await read(renderer, "driftglassTest.pausedCalls") as? [Bool] == [false, true])
        renderer.resume()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.pausedCalls") as? [Bool]) == [false, true, false] })
    }
}
