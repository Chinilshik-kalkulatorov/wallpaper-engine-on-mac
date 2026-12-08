import Foundation
import Testing
import WebKit
@testable import AgentCore
@testable import AgentRenderers

/// The network block and the storage of web wallpapers, proved against a real server on
/// 127.0.0.1 and real WebKit data stores. Nothing is put on screen.
///
/// What "arrived" means here is what the server saw, not what the page believes.
@Suite("Web wallpapers: network and storage", .serialized, .showsWindows)
@MainActor
struct WebIsolationTests {
    private func waitUntil(timeout: TimeInterval = 20, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return await condition()
    }

    private func read(_ renderer: WebRenderer, _ expression: String) async -> Any? {
        guard let text = await renderer.evaluateForTesting("JSON.stringify(\(expression))"),
              let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { return nil }
        return value is NSNull ? nil : value
    }

    /// The routes the page tries before it turns to navigating itself away.
    static let requestRoutes: Set<String> = [
        "fetch", "xhr", "image", "script", "module-import", "stylesheet", "css-import", "css-image", "font", "media", "object",
        "iframe", "websocket", "eventsource", "beacon", "preload", "prefetch", "anchor-ping", "form-post", "window-open",
        "worker-import", "worker-fetch", "service-worker",
    ]
    /// Navigations of the page itself.
    static let pageNavigations: Set<String> = ["top-location", "top-replace", "top-form", "top-anchor", "meta-refresh"]

    struct Outcome {
        /// Route names that reached the server.
        var arrived: Set<String>
        /// Connections the server accepted, with or without a request.
        var connections: Int
        /// What the page noted for each route.
        var page: [String: String]
        var status: WebStatus
        var location: String
    }

    /// Loads the test wallpaper `network-routes` against a fresh server and waits until it has
    /// tried everything.
    /// `target` replaces the address of the local server, for routes that must not go to a
    /// loopback address (which WebKit never sends through a proxy).
    private func tryRoutes(allowNetwork: Bool, defences: WebRenderer.Configuration.Defences, label: String,
                           target: String? = nil) async throws -> Outcome {
        let scratch = try Scratch()
        let server = try HitServer()
        defer { server.stop() }
        let item = try TestItems.item("network-routes")
        var properties = PropertySet(item: item)
        _ = try properties.apply(["target": .string(target ?? server.base)], replacing: true).get()
        let folder = try #require(item.folder)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload,
                                                      identity: WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url),
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.allowNetwork = allowNetwork
        configuration.defences = defences
        configuration.size = CGSize(width: 800, height: 600)
        configuration.properties = properties.payload()
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        let finished = await waitUntil(timeout: 30) { (await self.read(renderer, "window.driftglassTest && driftglassTest.done") as? Bool) == true }
        #expect(finished, "\(label): the page did not finish its attempts")
        // What was sent last needs a moment to arrive, or to not arrive.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        // The page's own counts (requests held back, navigations its guard stopped) come with
        // the page's answer to a question that has a time limit; under load the answer can miss
        // it, and the status then keeps the counts of the last answer (none yet: 0). So the
        // status is refreshed until the page has answered (`navigationGuard` is set from that
        // answer only), at most 15 s. Under a full run the count of refused navigations once
        // came out 1 of 5 here.
        var refreshes = 0
        let answeredBy = Date().addingTimeInterval(15)
        repeat {
            await renderer.refreshStatus(limit: 2)
            refreshes += 1
        } while renderer.status.web?.network.navigationGuard == nil && Date() < answeredBy
        if refreshes > 1 || renderer.status.web?.network.navigationGuard == nil {
            print("MEASURE \(label): the page's counts \(renderer.status.web?.network.navigationGuard == nil ? "never came" : "came") "
                + "after \(refreshes) refresh(es) of the status; delegate and guard refusals \(renderer.refusalCounts); \(MachineLoad.summary())")
        }
        let page = (await read(renderer, "driftglassTest.routes") as? [String: String]) ?? [:]
        let location = (await renderer.evaluateForTesting("location.href")) ?? ""
        let status = try #require(renderer.status.web)
        let outcome = Outcome(arrived: server.routes, connections: server.connections, page: page, status: status, location: location)
        // For the record in the test log: this is where NOTES.md takes its table from.
        print("ROUTES \(label): arrived \(outcome.arrived.sorted()) connections \(outcome.connections) "
            + "blocked \(status.network.blockedRequests) refused \(status.network.refusedNavigations) "
            + "caught by the dead-end proxy \(status.network.strayConnections ?? -1): \(status.network.strayHosts ?? [])")
        print("ROUTES \(label): page saw \(page.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; "))")
        return outcome
    }

    // MARK: Network

    @Test func withoutAnyBlockTheRoutesDoReachTheServer() async throws {
        // The control: it shows that the test can see a request that gets out. (Navigations of the
        // page itself are refused even here; that refusal cannot be switched off.)
        let outcome = try await tryRoutes(allowNetwork: false, defences: [], label: "no block")
        for route in ["fetch", "xhr", "image", "script", "stylesheet", "font", "iframe", "websocket", "eventsource", "beacon",
                      "form-post", "worker-fetch", "worker-import", "css-image", "css-import", "module-import", "object", "preload",
                      "anchor-ping"] {
            #expect(outcome.arrived.contains(route), "\(route) did not arrive even without a block, so the test cannot judge it")
        }
        #expect(outcome.arrived.isDisjoint(with: Self.pageNavigations))
        #expect(URL(string: outcome.location)?.path == "/index.html", "the page is at \(outcome.location)")
    }

    @Test func withTheNetworkOffNothingReachesTheServer() async throws {
        let outcome = try await tryRoutes(allowNetwork: false, defences: .all, label: "network off")
        #expect(outcome.arrived.isEmpty, "arrived: \(outcome.arrived.sorted())")
        // See connectionsWithoutARequest: the clicked link (`top-anchor`) opens one connection on
        // which nothing is sent; nothing else opens one.
        #expect(outcome.connections <= 1)
        #expect(URL(string: outcome.location)?.path == "/index.html", "the page is at \(outcome.location)")

        // The status says what was held back, by host name.
        #expect(!outcome.status.network.allowed)
        #expect(outcome.status.network.blockedRequests >= 10)
        #expect(outcome.status.network.blockedHosts.first?.host == "127.0.0.1")
        // The form that posts to the top frame is stopped by the policy header and counted there.
        #expect(outcome.status.network.refusedNavigations >= Self.pageNavigations.count - 1)
        #expect(outcome.status.network.refusedHosts.contains { $0.host == "127.0.0.1" })
        // The page saw failures, not answers.
        #expect(outcome.page["fetch"] == "failed")
        #expect(outcome.page["xhr"] == "failed")
        #expect(outcome.page["image"] == "failed")
        #expect(outcome.page["window-open"] == "null")
        #expect(outcome.page["webrtc"]?.hasPrefix("no interface") == true)
    }

    @Test func theRuleListAloneStopsEveryRequest() async throws {
        let outcome = try await tryRoutes(allowNetwork: false, defences: [.contentRules], label: "rule list only")
        #expect(outcome.arrived.isDisjoint(with: Self.requestRoutes), "arrived: \(outcome.arrived.sorted())")
        #expect(outcome.arrived.isDisjoint(with: Self.pageNavigations))
        // The rule list does not report: nothing is counted as blocked by it.
        #expect(outcome.status.network.blockedRequests == 0)
    }

    @Test func theDeadEndProxyAloneCatchesWhatTheEngineSends() async throws {
        // Loopback addresses are never sent to a proxy (measured: with the proxy alone every route
        // reached the server on 127.0.0.1), so the routes aim at a host name instead. It ends in
        // `.invalid` and never resolves: what the proxy does not catch goes nowhere either.
        let host = "stray.driftglass-probe.invalid"
        let outcome = try await tryRoutes(allowNetwork: false, defences: [.deadEndProxy], label: "dead-end proxy only",
                                          target: "http://\(host):8080")
        #expect(outcome.arrived.isEmpty, "arrived: \(outcome.arrived.sorted())")
        #expect((outcome.status.network.strayConnections ?? 0) >= 10)
        #expect(outcome.status.network.strayHosts?.first?.host == host, "\(outcome.status.network.strayHosts ?? [])")
        #expect(URL(string: outcome.location)?.path == "/index.html", "the page is at \(outcome.location)")
    }

    @Test func thePolicyHeaderAloneStopsWhatItCoversAndCountsIt() async throws {
        let outcome = try await tryRoutes(allowNetwork: false, defences: [.securityPolicy], label: "policy header only")
        for route in ["fetch", "xhr", "image", "script", "module-import", "stylesheet", "css-import", "css-image", "font", "media",
                      "iframe", "websocket", "eventsource", "beacon", "form-post", "worker-fetch", "worker-import"] {
            #expect(!outcome.arrived.contains(route), "\(route) arrived although the policy header covers it")
        }
        #expect(outcome.status.network.blockedRequests >= 10)
        #expect(outcome.status.network.blockedHosts.contains { $0.host == "127.0.0.1" })
    }

    @Test func withTheNetworkAllowedRequestsArriveButThePageStaysWhereItIs() async throws {
        let outcome = try await tryRoutes(allowNetwork: true, defences: .all, label: "network allowed")
        for route in ["fetch", "xhr", "image", "script", "stylesheet", "iframe", "websocket", "beacon", "worker-fetch"] {
            #expect(outcome.arrived.contains(route), "\(route) did not arrive although the network is allowed")
        }
        // A redirect is followed like any other answer.
        #expect(outcome.arrived.contains("redirect-followed"))
        #expect(outcome.status.network.allowed)
        #expect(outcome.status.network.blockedRequests == 0)
        // Leaving the item is refused with or without the network.
        #expect(outcome.arrived.isDisjoint(with: Self.pageNavigations), "arrived: \(outcome.arrived.sorted())")
        #expect(outcome.status.network.refusedNavigations >= Self.pageNavigations.count)
        #expect(URL(string: outcome.location)?.path == "/index.html", "the page is at \(outcome.location)")
        #expect(outcome.page["window-open"] == "null")
    }

    /// One route at a time, each against a server of its own, with the whole block in force:
    /// which of them make WebKit open a connection although no request is ever sent?
    @Test func connectionsWithoutARequest() async throws {
        let scratch = try Scratch()
        try scratch.write("item/project.json", #"{"type":"web","file":"index.html"}"#)
        try scratch.write("item/index.html", "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>routes</body></html>")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
        let folder = try #require(item.folder)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload,
                                                      identity: WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url),
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()

        let routes: [(name: String, script: String)] = [
            ("image", "new Image().src = T + '/hit/image'"),
            ("link-preconnect", "var l = document.createElement('link'); l.rel = 'preconnect'; l.href = T; document.head.appendChild(l)"),
            ("link-dns-prefetch", "var l = document.createElement('link'); l.rel = 'dns-prefetch'; l.href = T; document.head.appendChild(l)"),
            ("link-prefetch", "var l = document.createElement('link'); l.rel = 'prefetch'; l.href = T + '/hit/prefetch'; document.head.appendChild(l)"),
            ("link-preload", "var l = document.createElement('link'); l.rel = 'preload'; l.as = 'image'; l.href = T + '/hit/preload'; document.head.appendChild(l)"),
            ("iframe", "var f = document.createElement('iframe'); f.src = T + '/hit/iframe'; document.body.appendChild(f)"),
            ("window-open", "window.open(T + '/hit/window-open')"),
            ("location-href", "window.location.href = T + '/hit/top-location'"),
            ("location-replace", "window.location.replace(T + '/hit/top-replace')"),
            ("anchor-click", "var a = document.createElement('a'); a.href = T + '/hit/top-anchor'; document.body.appendChild(a); a.click()"),
            ("anchor-click-detached", "var a = document.createElement('a'); a.href = T + '/hit/top-anchor-detached'; a.click()"),
            ("anchor-click-prevented", "var a = document.createElement('a'); a.href = T + '/hit/x1'; document.body.appendChild(a); a.addEventListener('click', function (e) { e.preventDefault(); }); a.click()"),
            ("anchor-dispatch-event", "var a = document.createElement('a'); a.href = T + '/hit/x2'; document.body.appendChild(a); a.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }))"),
            ("anchor-click-blank-target", "var a = document.createElement('a'); a.href = T + '/hit/x3'; a.target = '_blank'; document.body.appendChild(a); a.click()"),
            ("anchor-click-download", "var a = document.createElement('a'); a.href = T + '/hit/x4'; a.download = 'x'; document.body.appendChild(a); a.click()"),
            ("navigation-navigate", "window.navigation.navigate(T + '/hit/x5')"),
            ("form-get-top", "var f = document.createElement('form'); f.method = 'get'; f.action = T + '/hit/x6'; f.target = '_top'; document.body.appendChild(f); f.submit()"),
            ("anchor-click-in-a-frame", "var f = document.createElement('iframe'); document.body.appendChild(f); var a = f.contentDocument.createElement('a'); a.href = T + '/hit/frame-anchor'; a.target = '_top'; f.contentDocument.body.appendChild(a); a.click()"),
            ("top-location-from-a-frame", "var f = document.createElement('iframe'); document.body.appendChild(f); f.contentWindow.eval('top.location.href = ' + JSON.stringify(T + '/hit/frame-top-location'))"),
            ("form-post-top", "var f = document.createElement('form'); f.method = 'post'; f.action = T + '/hit/top-form'; f.target = '_top'; document.body.appendChild(f); f.submit()"),
            ("meta-refresh", "var m = document.createElement('meta'); m.httpEquiv = 'refresh'; m.content = '0; url=' + T + '/hit/meta-refresh'; document.head.appendChild(m)"),
        ]
        var bare: [String] = []
        for route in routes {
            let server = try HitServer()
            _ = await renderer.evaluateForTesting("(function (T) { try { \(route.script); return 'tried'; } catch (error) { return 'threw ' + error.name; } })('\(server.base)')")
            try await Task.sleep(nanoseconds: 1_500_000_000)
            await renderer.refreshStatus(limit: 1)
            print("CONNECT \(route.name): \(server.connections) connection(s), requests \(server.requests); refused so far: delegate \(renderer.refusalCounts.delegate), "
                + "guard \(renderer.refusalCounts.guarded); caught by the dead-end proxy so far: \(renderer.status.web?.network.strayConnections ?? -1)")
            #expect(server.requests.isEmpty, "\(route.name): a request arrived: \(server.requests)")
            if server.connections > 0 { bare.append(route.name) }
            server.stop()
        }
        print("CONNECT routes that opened a connection without a request: \(bare)")
        #expect((await renderer.evaluateForTesting("location.pathname")) == "/index.html")
        await renderer.refreshStatus(limit: 2)
        let network = try #require(renderer.status.web?.network)
        print("CONNECT navigation guard in the page: \(String(describing: network.navigationGuard)); refused \(network.refusedNavigations): \(network.refusedHosts)")
        // Measured on macOS 26.5: a clicked link makes WebKit open a TCP connection to the target
        // before the navigation delegate is asked, and the Navigation API guard does not see
        // clicks in time. A link whose click is cancelled opens nothing ("anchor-click-prevented"),
        // so the monitor world cancels clicks on links out of the item in the capture phase on
        // `window`. That cannot reach a link outside the document: its click goes to the link
        // alone. No request is ever sent on such a connection; to a loopback address or the
        // Mac's own address it is direct, to any other host it ends at the dead-end proxy (see
        // `aClickedLinkToAnotherHostEndsAtTheDeadEndProxy`). Nothing else may open one.
        #expect(Set(bare).isSubset(of: ["anchor-click-detached"]), "connections without a request: \(bare)")
        #expect(network.refusedNavigations >= 5)
    }

    private func plainRenderer(_ scratch: Scratch, defences: WebRenderer.Configuration.Defences = .all) throws -> WebRenderer {
        try scratch.write("item/project.json", #"{"type":"web","file":"index.html"}"#)
        try scratch.write("item/index.html", "<!doctype html><html><head><meta charset=\"utf-8\"></head><body>click</body></html>")
        let item = try ItemResolver.resolve(path: scratch.url.appendingPathComponent("item").path).get()
        let folder = try #require(item.folder)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload,
                                                      identity: WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url),
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.defences = defences
        return WebRenderer(configuration: configuration)
    }

    private static func click(_ url: String, attached: Bool) -> String {
        "(function () { var a = document.createElement('a'); a.href = '\(url)'; \(attached ? "document.body.appendChild(a); " : "")a.click(); return 'clicked'; })()"
    }

    /// The connection a clicked link opens (see above), when the link names a host that is not a
    /// loopback address. A link in the document: its click is cancelled before WebKit opens
    /// anything. A link outside the document: the connection ends at the dead-end proxy of the
    /// agent, which writes down the host it was meant for. The name ends in `.invalid` (RFC 6761),
    /// so it never resolves and nothing could leave the machine even if the proxy were bypassed.
    @Test func aClickedLinkToAnotherHostEndsAtTheDeadEndProxy() async throws {
        let scratch = try Scratch()
        let renderer = try plainRenderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        let host = "stray.driftglass-probe.invalid"

        _ = await renderer.evaluateForTesting(Self.click("http://\(host):8080/hit/click", attached: true))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await renderer.refreshStatus(limit: 2)
        var network = try #require(renderer.status.web?.network)
        print("STRAY clicked link in the document: caught \(network.strayConnections ?? -1); refused \(network.refusedNavigations): \(network.refusedHosts)")
        #expect(network.strayConnections == 0, "the cancelled click still opened a connection")
        #expect(network.refusedHosts.contains { $0.host == host })

        _ = await renderer.evaluateForTesting(Self.click("http://\(host):8080/hit/click-detached", attached: false))
        _ = await waitUntil(timeout: 5) { (renderer.status.web?.network.strayConnections ?? 0) > 0 }
        await renderer.refreshStatus(limit: 2)
        network = try #require(renderer.status.web?.network)
        print("STRAY clicked link outside the document: caught \(network.strayConnections ?? -1): \(network.strayHosts ?? []); refused \(network.refusedNavigations): \(network.refusedHosts)")
        #expect((network.strayConnections ?? 0) >= 1, "the connection of the detached link did not reach the dead-end proxy")
        #expect(network.strayHosts?.contains { $0.host == host } == true, "\(network.strayHosts ?? [])")
        #expect((await renderer.evaluateForTesting("location.pathname")) == "/index.html")
    }

    /// Whether WebKit sends the Mac's own LAN address through the proxy depends on the network:
    /// on 2026-11-18 a fetch with the proxy alone reached a server there; on 2026-11-26, on a
    /// phone's hotspot and on a home network alike, the proxy caught it. Both are recorded (the
    /// fetch must have gone one way or the other); what is asserted is the part that matters:
    /// with every defence in force nothing reaches such a server but the bare connection of a
    /// link outside the document.
    @Test func theMachinesOwnAddressIsNotProxied() async throws {
        guard let address = LocalAddress.lan() else {
            print("LAN no non-loopback IPv4 address on this Mac; nothing to measure")
            return
        }
        // The proxy alone: what reaches a server on the Mac's own address.
        do {
            let server = try HitServer(address: address)
            defer { server.stop() }
            let scratch = try Scratch()
            let renderer = try plainRenderer(scratch, defences: [.deadEndProxy])
            defer { renderer.teardown() }
            _ = try await renderer.prepare()
            renderer.resume()
            _ = await renderer.evaluateForTesting("fetch('\(server.base)/hit/fetch').catch(function () {}); 'asked'")
            _ = await waitUntil(timeout: 5) { server.routes.contains("fetch") }
            await renderer.refreshStatus(limit: 2)
            let caught = renderer.status.web?.network.strayConnections ?? 0
            let arrived = server.routes.contains("fetch")
            print("LAN proxy alone: arrived \(server.routes.sorted()), caught by the proxy \(caught) "
                + "(\(arrived ? "the own address is not proxied on this network" : "the own address is proxied on this network"))")
            #expect(arrived != (caught > 0), "the fetch must either arrive or be caught by the proxy: arrived \(arrived), caught \(caught)")
        }
        // Every defence: links in the document are cancelled; nothing else arrives.
        let server = try HitServer(address: address)
        defer { server.stop() }
        let scratch = try Scratch()
        let renderer = try plainRenderer(scratch)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        _ = await renderer.evaluateForTesting("fetch('\(server.base)/hit/fetch').catch(function () {}); 'asked'")
        _ = await renderer.evaluateForTesting(Self.click("\(server.base)/hit/click", attached: true))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        print("LAN every defence, link in the document: \(server.connections) connection(s), requests \(server.requests)")
        #expect(server.connections == 0)
        _ = await renderer.evaluateForTesting(Self.click("\(server.base)/hit/click-detached", attached: false))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        print("LAN every defence, link outside the document: \(server.connections) connection(s), requests \(server.requests)")
        #expect(server.requests.isEmpty, "a request arrived: \(server.requests)")
        #expect(server.connections <= 1)
    }

    // MARK: Storage

    /// Loads the storage test wallpaper from `folder` with its own persistent store and returns
    /// what the page found there. The renderer is gone when this returns.
    private func visit(_ folder: URL, runtime: URL, remember: String?) async throws -> (visits: Int?, note: String?, status: WebStatus, audioCalls: Int?) {
        let item = try ItemResolver.resolve(path: folder.path).get()
        let itemFolder = try #require(item.folder)
        var configuration = WebRenderer.Configuration(folder: itemFolder, entry: item.payload,
                                                      identity: WebItemIdentity.derive(folder: itemFolder, libraryItems: nil, runtimeDirectory: runtime),
                                                      rulesDirectory: runtime.appendingPathComponent("cache/web/rules", isDirectory: true))
        configuration.storage = .persistent
        configuration.storeIndex = runtime.appendingPathComponent("cache/web/stores.json")
        configuration.properties = PropertySet(item: item).payload()
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        #expect(await waitUntil { (await self.read(renderer, "driftglassTest.userCalls") as? Int ?? 0) >= 1 })
        let seen = (await read(renderer, "driftglassTest") as? [String: Any]) ?? [:]
        if let remember {
            #expect(await renderer.evaluateForTesting("driftglassRemember(\(WebScripts.literal(remember)))") == remember)
        }
        // The registered audio listener gets a second in which it must not be called.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        await renderer.refreshStatus(limit: 2)
        let audioCalls = await read(renderer, "driftglassTest.audioCalls + driftglassTest.mediaCalls") as? Int
        return (seen["visits"] as? Int, seen["note"] as? String, try #require(renderer.status.web), audioCalls)
    }

    @Test func eachWallpaperHasItsOwnStorageAndKeepsIt() async throws {
        let scratch = try Scratch()
        let runtime = scratch.url.appendingPathComponent("runtime", isDirectory: true)
        let index = runtime.appendingPathComponent("cache/web/stores.json")
        // Two copies of the same wallpaper in two folders are two wallpapers.
        let source = try #require(try TestItems.item("storage-audio").folder)
        let first = scratch.url.appendingPathComponent("first")
        let second = scratch.url.appendingPathComponent("second")
        try FileManager.default.copyItem(at: source, to: first)
        try FileManager.default.copyItem(at: source, to: second)

        let one = try await visit(first, runtime: runtime, remember: "kept by the first")
        #expect(one.visits == 1)
        #expect(one.note == nil)
        #expect(one.status.dataStore != nil)

        // The second wallpaper sees nothing of the first.
        let other = try await visit(second, runtime: runtime, remember: nil)
        #expect(other.visits == 1)
        #expect(other.note == nil)
        #expect(other.status.dataStore != one.status.dataStore)
        #expect(other.status.origin != one.status.origin)

        // The first one again, in a new web view: its storage is still there.
        let again = try await visit(first, runtime: runtime, remember: nil)
        #expect(again.visits == 2)
        #expect(again.note == "kept by the first")
        #expect(again.status.dataStore == one.status.dataStore)
        #expect(again.status.origin == one.status.origin)

        // Another run-time directory is another agent: a fresh store for the same folder.
        let elsewhere = scratch.url.appendingPathComponent("runtime-2", isDirectory: true)
        let fresh = try await visit(first, runtime: elsewhere, remember: nil)
        #expect(fresh.visits == 1)
        #expect(fresh.note == nil)
        #expect(fresh.status.dataStore != one.status.dataStore)

        // The index knows the stores, and with it they can be removed again. WebKit lets go of a
        // store a moment after its last web view is gone, so removal is tried for a while.
        #expect(WebDataStores.recorded(index: index).count == 2)
        #expect(Set(WebDataStores.recorded(index: index).values.map(\.uuidString)) == Set([one.status.dataStore, other.status.dataStore].compactMap { $0 }))
        for directory in [runtime, elsewhere] {
            let storeIndex = directory.appendingPathComponent("cache/web/stores.json")
            var failed: [String: String] = ["": "not tried"]
            _ = await waitUntil(timeout: 30) {
                failed = await WebDataStores.removeAll(index: storeIndex).failed
                return failed.isEmpty
            }
            #expect(failed.isEmpty, "stores left behind: \(failed)")
            #expect(WebDataStores.recorded(index: storeIndex).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: storeIndex.path))
        }
        let left: [UUID] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.fetchAllDataStoreIdentifiers { continuation.resume(returning: $0) }
        }
        for identifier in [one.status.dataStore, other.status.dataStore, fresh.status.dataStore].compactMap({ $0 }) {
            #expect(!left.map(\.uuidString).contains(identifier), "store \(identifier) still exists")
        }
        // WebKit made a folder for the stores of this process; it goes too when nothing is left in
        // it (rmdir removes only an empty directory).
        let webKit = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/WebKit/\(ProcessInfo.processInfo.processName)", isDirectory: true)
        _ = rmdir(webKit.appendingPathComponent("WebsiteDataStore").path)
        _ = rmdir(webKit.path)
    }

    @Test func audioAndMediaListenersAreAcceptedListedAndNeverCalled() async throws {
        let scratch = try Scratch()
        let item = try TestItems.item("storage-audio")
        let folder = try #require(item.folder)
        var configuration = WebRenderer.Configuration(folder: folder, entry: item.payload,
                                                      identity: WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: scratch.url),
                                                      rulesDirectory: scratch.url.appendingPathComponent("rules", isDirectory: true))
        configuration.storage = .ephemeral
        configuration.properties = PropertySet(item: item).payload()
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        _ = try await renderer.prepare()
        renderer.resume()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        await renderer.refreshStatus(limit: 2)
        let seen = try #require(await read(renderer, "driftglassTest") as? [String: Any])
        #expect((seen["registered"] as? [String])?.count == 6)
        #expect(seen["audioCalls"] as? Int == 0)
        #expect(seen["mediaCalls"] as? Int == 0)
        #expect(seen["visits"] as? Int == 1)
        // The audio listener is served since increment 6 (by the agent's hub, which this test
        // does not have: so it is not called here): the renderer reads sound.
        #expect(renderer.readsAudio && renderer.status.web?.api.audioListeners == 1)
        #expect(renderer.status.web?.api.requestedUnsupported == [
            "wallpaperRegisterMediaPlaybackListener", "wallpaperRegisterMediaPropertiesListener",
            "wallpaperRegisterMediaStatusListener", "wallpaperRegisterMediaThumbnailListener", "wallpaperRegisterMediaTimelineListener",
        ])
        // The constants a playback listener would compare with exist.
        #expect(await read(renderer, "[wallpaperMediaIntegration.PLAYBACK_STOPPED, wallpaperMediaIntegration.PLAYBACK_PLAYING, wallpaperMediaIntegration.PLAYBACK_PAUSED]") as? [Int] == [0, 1, 2])
        // The page cannot reach the counter of blocked requests.
        #expect(await renderer.evaluateForTesting("typeof globalThis.__driftglassBlocked") == "undefined")
    }
}
