import Foundation
import Testing
@testable import LibraryKit
import LibraryCLI

// The web requests of the Workshop catalogue (rule 6 of the increment 11 contract), the live
// shape check and the `workshop` commands. The real transport is driven against `StubProtocol`:
// every request is answered inside the process, and one for a host no test registered fails.

final class SleepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func add(_ seconds: Double) {
        lock.withLock { values.append(seconds) }
    }

    var all: [Double] { lock.withLock { values } }
}

/// The real transport, pointed at a stub server, with a clock that only moves when it sleeps.
struct NetworkHarness {
    let server: StubServer
    let clock = TestClock()
    let sleeps = SleepLog()

    init(_ handler: @escaping @Sendable (StubServer.Request, Int) -> StubServer.Reply) {
        server = StubServer(handler: handler)
    }

    func configuration() -> WorkshopNetworkTransport.Configuration {
        var configuration = WorkshopNetworkTransport.Configuration()
        // The stub's host name stands in for all three kinds of host.
        configuration.rules.communityHost = server.host
        configuration.rules.apiHost = server.host
        let make = configuration.makeSessionConfiguration
        configuration.makeSessionConfiguration = { configuration in
            let session = make(configuration)
            session.protocolClasses = [StubProtocol.self]
            return session
        }
        let clock = self.clock
        let sleeps = self.sleeps
        configuration.now = { clock.now }
        configuration.sleep = { seconds in
            sleeps.add(seconds)
            clock.advance(seconds)
        }
        return configuration
    }

    func page(_ path: String = "/workshop/browse/?appid=431960") -> WorkshopRequest {
        WorkshopRequest(kind: .page, url: URL(string: "https://\(server.host)\(path)")!)
    }
}

@Suite struct WorkshopRequestRuleTests {
    @Test func onlyTheThreeKindsOfAddressAreAllowed() {
        let rules = WorkshopRequestRules()
        func allowed(_ kind: WorkshopRequest.Kind, _ address: String, form: [WorkshopRequest.Field] = []) -> Bool {
            guard let url = URL(string: address) else { return false }
            return catalogErrorNow { try rules.check(WorkshopRequest(kind: kind, url: url, form: form)) } == nil
        }
        // GET steamcommunity.com.
        #expect(allowed(.page, "https://steamcommunity.com/workshop/browse/?appid=431960"))
        #expect(!allowed(.page, "http://steamcommunity.com/workshop/browse/"))
        #expect(!allowed(.page, "https://store.steampowered.com/app/431960"))
        #expect(!allowed(.page, "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/"))
        #expect(!allowed(.page, "https://www.steamcommunity.com/"))
        #expect(!allowed(.page, "https://steamcommunity.com.example.org/"))
        #expect(!allowed(.page, "https://steamcommunity.com:8443/"))
        #expect(!allowed(.page, "https://someone@steamcommunity.com/"))
        #expect(!allowed(.page, "https://login.steampowered.com/"))
        #expect(!allowed(.page, "https://steamcommunity.com/workshop/", form: [WorkshopRequest.Field("a", "b")]))
        // POST api.steampowered.com.
        #expect(allowed(.api, "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/", form: [WorkshopRequest.Field("itemcount", "1")]))
        #expect(!allowed(.api, "https://steamcommunity.com/actions/"))
        #expect(!allowed(.api, "http://api.steampowered.com/"))
        // Pictures from the three named hosts and their subdomains.
        for good in ["https://images.steamusercontent.com/ugc/1/A/", "https://steamusercontent.com/x", "https://cdn.fastly.steamstatic.com/a.png",
                     "https://steamuserimages-a.akamaihd.net/ugc/1/B/", "https://IMAGES.STEAMUSERCONTENT.COM/ugc/1/A/"] {
            #expect(allowed(.picture, good), "\(good)")
            #expect(rules.isPictureAddress(good), "\(good)")
        }
        for bad in ["http://images.steamusercontent.com/ugc/1/A/", "https://evilsteamstatic.com/a.png", "https://steamstatic.com.example.org/a.png",
                    "https://img.youtube.com/vi/x/default.jpg", "https://steamcommunity.com/a.png", "ftp://images.steamusercontent.com/a"] {
            #expect(!allowed(.picture, bad), "\(bad)")
            #expect(!rules.isPictureAddress(bad), "\(bad)")
        }
        #expect(WorkshopRequest(kind: .page, url: URL(string: "https://steamcommunity.com/")!).method == "GET")
        #expect(WorkshopRequest(kind: .picture, url: URL(string: "https://steamstatic.com/a")!).method == "GET")
        #expect(WorkshopRequest(kind: .api, url: URL(string: "https://api.steampowered.com/")!).method == "POST")
    }

    @Test func aRedirectToASignInAddressIsToldApart() {
        let rules = WorkshopRequestRules()
        for address in ["https://login.steampowered.com/login/?goto=x", "https://steamcommunity.com/login/home/?goto=workshop", "https://steamcommunity.com/openid/login",
                        "https://store.steampowered.com/login/"] {
            #expect(WorkshopRequestRules.isSignIn(URL(string: address)!), "\(address)")
            #expect(rules.verdict(onRedirectTo: URL(string: address)!, of: .page) == .signIn)
        }
        #expect(!WorkshopRequestRules.isSignIn(URL(string: "https://steamcommunity.com/id/someone/myworkshopfiles/?appid=431960")!))
        #expect(rules.verdict(onRedirectTo: URL(string: "https://steamcommunity.com/id/someone/myworkshopfiles/")!, of: .page) == .follow)
        #expect(rules.verdict(onRedirectTo: URL(string: "https://store.steampowered.com/agecheck/app/431960/")!, of: .page) == .foreign)
        #expect(rules.verdict(onRedirectTo: URL(string: "http://steamcommunity.com/workshop/")!, of: .page) == .foreign)
        #expect(rules.verdict(onRedirectTo: URL(string: "https://cdn.akamai.steamstatic.com/a.png")!, of: .picture) == .follow)
        #expect(rules.verdict(onRedirectTo: URL(string: "https://pictures.example.org/a.png")!, of: .picture) == .foreign)
    }

    @Test func theSessionIsSignedOutAndKeepsNothing() throws {
        let configuration = WorkshopNetworkTransport.Configuration()
        let session = configuration.makeSessionConfiguration(configuration)
        #expect(session.httpCookieStorage == nil)
        #expect(session.httpShouldSetCookies == false)
        #expect(session.httpCookieAcceptPolicy == .never)
        #expect(session.urlCredentialStorage == nil)
        #expect(session.urlCache == nil)
        #expect(session.timeoutIntervalForRequest == 20 && session.timeoutIntervalForResource == 20)
        // 1.1.0: pages one a second; pictures 6 at a time per host without pacing, frame 0 by ranges.
        #expect(configuration.pacingSeconds == 1 && configuration.picturePacingSeconds == 0 && configuration.maximumAttempts == 4)
        #expect(configuration.picturesPerHost == 6 && configuration.pictureThrottleSeconds == 60 && configuration.throttledPictureInterval == 1)
        #expect(configuration.firstFrameChunkBytes == 64 * 1024 && configuration.firstFrameMaximumBytes == 2 * 1024 * 1024)
        #expect(configuration.maximumPageBytes == 16 * 1024 * 1024 && configuration.maximumPictureBytes == 8 * 1024 * 1024)
        // Nothing of this Mac is in the client name.
        #expect(configuration.userAgent.hasPrefix("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"))
        let transport = WorkshopNetworkTransport(configuration: configuration)
        let request = try transport.urlRequest(for: WorkshopRequest(kind: .page, url: URL(string: "https://steamcommunity.com/workshop/browse/?appid=431960")!))
        #expect(request.httpMethod == "GET" && request.httpShouldHandleCookies == false && request.timeoutInterval == 20)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil && request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == "en")
        #expect(catalogErrorNow { _ = try transport.urlRequest(for: WorkshopRequest(kind: .page, url: URL(string: "https://example.org/")!)) } != nil)
    }
}

@Suite struct WorkshopNetworkTransportTests {
    @Test func aPageIsAGetAndTheApiAPostWithNothingButItsFields() async throws {
        let harness = NetworkHarness { request, _ in
            request.method == "POST" ? .json("{\"response\":{}}") : StubServer.Reply(status: 200, headers: ["Set-Cookie": "sessionid=abc; Path=/"], body: Data("<html>page</html>".utf8))
        }
        let transport = WorkshopNetworkTransport(configuration: harness.configuration())
        #expect(try await transport.send(harness.page()) == Data("<html>page</html>".utf8))
        let api = WorkshopRequest(kind: .api, url: URL(string: "https://\(harness.server.host)/ISteamRemoteStorage/GetPublishedFileDetails/v1/")!,
                                  form: [WorkshopRequest.Field("itemcount", "1"), WorkshopRequest.Field("publishedfileids[0]", "3900000101")])
        #expect(try await transport.send(api) == Data("{\"response\":{}}".utf8))
        let requests = harness.server.requests
        #expect(requests.map(\.method) == ["GET", "POST"])
        #expect(requests[0].body.isEmpty)
        #expect(requests[1].fields.map(\.name) == ["itemcount", "publishedfileids[0]"] && requests[1].fields.map(\.value) == ["1", "3900000101"])
        #expect(requests[1].headers["Content-Type"] == "application/x-www-form-urlencoded")
        for request in requests {
            #expect(request.headers["Cookie"] == nil && request.headers["Authorization"] == nil)
            #expect(request.headers["User-Agent"]?.hasPrefix("Mozilla/5.0") == true)
            #expect(request.headers["Accept-Language"] == "en")
        }
        #expect(await transport.startedRequests == 2)
    }

    @Test func requestsStartAtLeastASecondApart() async throws {
        let harness = NetworkHarness { _, _ in StubServer.Reply(status: 200, body: Data("ok".utf8)) }
        let clock = harness.clock
        let sleeps = harness.sleeps
        let transport = WorkshopNetworkTransport(configuration: harness.configuration())
        let start = clock.now
        for _ in 0..<3 { _ = try await transport.send(harness.page()) }
        // The clock moves only by the waits: two of one second each.
        #expect(sleeps.all == [1, 1])
        #expect(clock.now.timeIntervalSince(start) == 2)
        // After a pause longer than the pacing the next request starts at once.
        clock.advance(5)
        _ = try await transport.send(harness.page())
        #expect(sleeps.all == [1, 1])
        #expect(harness.server.requests.count == 4)
    }

    @Test func tooManyRequestsAndServerErrorsAreTriedFourTimes() async throws {
        let recovering = NetworkHarness { _, number in
            switch number {
            case 1: return StubServer.Reply(status: 429)
            case 2: return StubServer.Reply(status: 503)
            default: return StubServer.Reply(status: 200, body: Data("at last".utf8))
            }
        }
        let transport = WorkshopNetworkTransport(configuration: recovering.configuration())
        #expect(try await transport.send(recovering.page()) == Data("at last".utf8))
        #expect(recovering.server.requests.count == 3)
        // The waits before the second and the third attempt; they also cover the pacing.
        #expect(recovering.sleeps.all == [2, 4])

        let failing = NetworkHarness { _, _ in StubServer.Reply(status: 500) }
        let error = await catalogError { _ = try await WorkshopNetworkTransport(configuration: failing.configuration()).send(failing.page()) }
        guard case .unavailable(let detail)? = error else {
            Issue.record("four failures should be unavailable")
            return
        }
        #expect(detail.contains("HTTP 500") && detail.contains("after 4 attempts"))
        #expect(failing.server.requests.count == 4)
        #expect(failing.sleeps.all == [2, 4, 8])

        // The server's own Retry-After counts when it is longer.
        let patient = NetworkHarness { _, number in number == 1 ? StubServer.Reply(status: 429, headers: ["Retry-After": "30"]) : StubServer.Reply(status: 200) }
        _ = try await WorkshopNetworkTransport(configuration: patient.configuration()).send(patient.page())
        #expect(patient.sleeps.all == [30])

        // A request may ask for fewer attempts than four, never for more.
        let twice = NetworkHarness { _, _ in StubServer.Reply(status: 500) }
        var short = twice.page()
        short.maximumAttempts = 2
        guard case .unavailable(let shortDetail)? = await catalogError({ _ = try await WorkshopNetworkTransport(configuration: twice.configuration()).send(short) }) else {
            Issue.record("two failures should be unavailable")
            return
        }
        #expect(shortDetail.contains("after 2 attempts") && twice.server.requests.count == 2)
        let greedy = NetworkHarness { _, _ in StubServer.Reply(status: 503) }
        var long = greedy.page()
        long.maximumAttempts = 9
        _ = await catalogError { _ = try await WorkshopNetworkTransport(configuration: greedy.configuration()).send(long) }
        #expect(greedy.server.requests.count == 4)

        // Any other status is an answer: not tried again.
        for status in [404, 403, 400] {
            let refusing = NetworkHarness { _, _ in StubServer.Reply(status: status) }
            guard case .unavailable? = await catalogError({ _ = try await WorkshopNetworkTransport(configuration: refusing.configuration()).send(refusing.page()) }) else {
                Issue.record("HTTP \(status) should be unavailable")
                continue
            }
            #expect(refusing.server.requests.count == 1)
        }
    }

    @Test func aReplyLargerThanItsLimitIsRefused() async throws {
        let harness = NetworkHarness { request, _ in
            StubServer.Reply(status: 200, body: Data(repeating: 0x41, count: request.url.path.contains("small") ? 1000 : 1001))
        }
        var configuration = harness.configuration()
        configuration.maximumPageBytes = 1000
        configuration.maximumPictureBytes = 500
        let transport = WorkshopNetworkTransport(configuration: configuration)
        #expect(try await transport.send(harness.page("/small")).count == 1000)
        guard case .unavailable(let detail)? = await catalogError({ _ = try await transport.send(harness.page("/large")) }) else {
            Issue.record("a page over the limit should be refused")
            return
        }
        #expect(detail.contains("larger than 1000 bytes"))
        // A picture has its own, smaller limit.
        let picture = WorkshopRequest(kind: .picture, url: URL(string: "https://\(harness.server.host)/small")!)
        guard case .unavailable(let pictureDetail)? = await catalogError({ _ = try await transport.send(picture) }) else {
            Issue.record("a picture over the limit should be refused")
            return
        }
        #expect(pictureDetail.contains("larger than 500 bytes"))
        // Not tried again: the same server would send the same reply.
        #expect(harness.server.requests.count == 3)
    }

    @Test func aRedirectToASignInPageIsAnErrorAndIsNotFollowed() async throws {
        let harness = NetworkHarness { request, _ in
            switch request.url.path {
            case "/my/files": return StubServer.Reply(status: 302, headers: ["Location": "https://\(request.url.host ?? "")/login/home/?goto=my"])
            case "/profiles/76561198000000011/files": return StubServer.Reply(status: 302, headers: ["Location": "/id/harbour/files?appid=431960"])
            case "/id/harbour/files": return StubServer.Reply(status: 200, body: Data("the author's page".utf8))
            case "/elsewhere": return StubServer.Reply(status: 301, headers: ["Location": "https://elsewhere.example.org/landing"])
            case "/login-host": return StubServer.Reply(status: 302, headers: ["Location": "https://login.example-steam.invalid/x"])
            default: return StubServer.Reply(status: 200, body: Data("should never be asked".utf8))
            }
        }
        let transport = WorkshopNetworkTransport(configuration: harness.configuration())
        guard case .signInRequired? = await catalogError({ _ = try await transport.send(harness.page("/my/files")) }) else {
            Issue.record("a redirect to the sign-in path should be sign-in")
            return
        }
        #expect(harness.server.requests.map(\.url.path) == ["/my/files"])
        guard case .signInRequired? = await catalogError({ _ = try await transport.send(harness.page("/login-host")) }) else {
            Issue.record("a redirect to a login host should be sign-in")
            return
        }
        // A redirect to another host is refused; one inside the community site is followed.
        guard case .refused? = await catalogError({ _ = try await transport.send(harness.page("/elsewhere")) }) else {
            Issue.record("a redirect to another host should be refused")
            return
        }
        #expect(try await transport.send(harness.page("/profiles/76561198000000011/files")) == Data("the author's page".utf8))
        #expect(harness.server.requests.map(\.url.path) == ["/my/files", "/login-host", "/elsewhere", "/profiles/76561198000000011/files", "/id/harbour/files"])
        #expect(WorkshopCatalogError.signInRequired("x").code == "sign-in")
    }

    @Test func aRequestOutsideTheRulesOrTheBudgetNeverLeaves() async throws {
        let harness = NetworkHarness { _, _ in StubServer.Reply(status: 200, body: Data("ok".utf8)) }
        var configuration = harness.configuration()
        configuration.requestBudget = 2
        let transport = WorkshopNetworkTransport(configuration: configuration)
        guard case .refused? = await catalogError({ _ = try await transport.send(WorkshopRequest(kind: .page, url: URL(string: "https://example.org/")!)) }) else {
            Issue.record("another host should be refused")
            return
        }
        guard case .refused? = await catalogError({ _ = try await transport.send(WorkshopRequest(kind: .page, url: URL(string: "http://\(harness.server.host)/")!)) }) else {
            Issue.record("http should be refused")
            return
        }
        #expect(harness.server.requests.isEmpty)
        _ = try await transport.send(harness.page("/1"))
        _ = try await transport.send(harness.page("/2"))
        guard case .refused(let detail)? = await catalogError({ _ = try await transport.send(harness.page("/3")) }) else {
            Issue.record("the third request should be over the budget")
            return
        }
        #expect(detail.contains("budget of 2"))
        #expect(harness.server.requests.map(\.url.path) == ["/1", "/2"])
    }

    @Test func theOlderApiClientDoesNotFollowASignInRedirectEither() async throws {
        // `metadata refresh` and the preview images go through `WorkshopClient` (increment 2); the same rule holds there.
        let server = StubServer { request, _ in
            switch request.url.path {
            case "/ISteamRemoteStorage/GetPublishedFileDetails/v1": return StubServer.Reply(status: 302, headers: ["Location": "https://\(request.url.host ?? "")/login/?goto=api"])
            case "/moved.png": return StubServer.Reply(status: 302, headers: ["Location": "https://elsewhere.example.org/a.png"])
            default: return StubServer.Reply(status: 200, body: Data("should never be asked".utf8))
            }
        }
        let client = WorkshopClient(configuration: server.configuration())
        #expect(await libraryErrorAsync { _ = try await client.fileDetails(ids: ["3900000101"]) }?.kind == "network")
        #expect(await libraryErrorAsync { _ = try await client.fetchPreview(address: "https://\(server.host)/moved.png") }?.kind == "network")
        // Neither target was asked, and a refused redirect is not tried again.
        #expect(server.requests.map(\.url.path) == ["/ISteamRemoteStorage/GetPublishedFileDetails/v1", "/moved.png"])
    }

    @Test func theMemoryTransportAppliesTheSameRules() async throws {
        let transport = WorkshopMemoryTransport(pages: ["https://steamcommunity.com/workshop/": "a page"])
        #expect(try await transport.send(WorkshopRequest(kind: .page, url: URL(string: "https://steamcommunity.com/workshop/")!)) == Data("a page".utf8))
        guard case .refused? = await catalogError({ _ = try await transport.send(WorkshopRequest(kind: .page, url: URL(string: "https://example.org/")!)) }) else {
            Issue.record("another host should be refused")
            return
        }
        guard case .unavailable? = await catalogError({ _ = try await transport.send(WorkshopRequest(kind: .page, url: URL(string: "https://steamcommunity.com/other")!)) }) else {
            Issue.record("a page the table lacks is unavailable")
            return
        }
        #expect(transport.requests.count == 3)
    }
}

// MARK: The live shape check, against pages in memory

enum CheckPages {
    static let first: WorkshopBrowseItem = {
        var tile = Sample.tile("3900000101", "Quiet Harbour")
        tile.timeUpdated = 1_794_267_678
        return tile
    }()
    static let preset: WorkshopBrowseItem = {
        var tile = Sample.tile("3900000103", "Старый маяк", tags: ["Web", "Everyone", "Approved", "Abstract", "Preset"], creator: Sample.otherCreator, author: "Mossy Fern", size: 2_718_944)
        tile.timeCreated = 1_794_267_678
        tile.timeUpdated = 1_794_267_678
        return tile
    }()
    static let second = Sample.tile("3900000104", "Tin Roof", tags: ["Video", "Everyone", "Approved", "Relaxing"])

    static var base: WorkshopQuery { WorkshopQuery(sort: .trendYear, requiredTags: WorkshopShapeCheck.requiredTags, excludedTags: WorkshopShapeCheck.excludedTags) }
    static var search: WorkshopQuery {
        var query = base
        query.sort = .topRated
        query.searchText = WorkshopShapeCheck.defaultSearchText
        return query
    }
    static var recent: WorkshopQuery {
        var query = base
        query.sort = .mostRecent
        query.page = 2
        query.excludedTags += WorkshopShapeCheck.manyExcluded
        return query
    }
    static var presets: WorkshopQuery {
        var query = base
        query.requiredTags.append("Preset")
        return query
    }

    /// The pages a healthy Steam answers the check with.
    static func table(withPreset: Bool = true, searchServed: WorkshopQuery? = nil) -> [String: String] {
        [
            base.address(): WorkshopSamplePages.browsePage(query: base, items: [first, second], totalCount: 9813),
            search.address(): WorkshopSamplePages.browsePage(query: search, items: [second, first], totalCount: 412, served: searchServed),
            recent.address(): WorkshopSamplePages.browsePage(query: recent, items: [second], totalCount: 31),
            presets.address(): WorkshopSamplePages.browsePage(query: presets, items: withPreset ? [preset] : [], totalCount: withPreset ? 1 : 0),
            WorkshopCatalog.itemAddress(id: first.workshopID): WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now),
            WorkshopCatalog.itemAddress(id: preset.workshopID): WorkshopSamplePages.itemPage(Sample.presetPage(), now: Sample.now),
            WorkshopCatalog.authorAddress(steamID: Sample.creator): WorkshopSamplePages.authorPage(Sample.authorPage()),
        ]
    }

    static func transport(_ table: [String: String]) -> WorkshopMemoryTransport {
        let reply = WorkshopSamplePages.fileDetailsReply([first.record(fetchedAt: 0), WorkshopFileDetails(workshopID: WorkshopShapeCheck.absentID, result: 9, fetchedAt: 0)])
        return pagesTransport(table, api: { _ in Data(reply.utf8) })
    }
}

@Suite struct WorkshopShapeCheckTests {
    @Test func aHealthyWorkshopPassesInEightRequestsOfApprovedAndEveryoneOnly() async throws {
        let transport = CheckPages.transport(CheckPages.table())
        let report = await WorkshopShapeCheck.run(transport: transport, now: { Sample.now })
        for step in report.steps { #expect(step.ok, "\(step.name): \(step.problem ?? step.missing.joined(separator: ", ")) \(step.notes)") }
        #expect(report.ok && report.steps.count == 8 && report.requests == 8 && report.maximumRequests == 12)
        let requests = transport.requests
        #expect(requests.count == 8)
        #expect(requests.filter { $0.kind == .picture }.isEmpty)
        #expect(requests.map(\.kind) == [.page, .page, .page, .page, .page, .page, .page, .api])
        // The page of the id that does not exist is not asked; only the API hears of it.
        #expect(!requests.contains { $0.kind == .page && $0.url.absoluteString.contains("id=\(WorkshopShapeCheck.absentID)&") })
        #expect(requests.filter { $0.url.path.hasPrefix("/workshop/browse") }.count == 4)
        for request in requests where request.url.path.hasPrefix("/workshop/browse") {
            let address = request.url.absoluteString
            #expect(address.contains("requiredtags%5B%5D=Approved") && address.contains("requiredtags%5B%5D=Everyone"))
            #expect(address.contains("excludedtags%5B%5D=Questionable") && address.contains("excludedtags%5B%5D=Mature"))
        }
        // The report names keys and counts; it carries no title and no description.
        let text = report.lines.joined(separator: "\n")
        #expect(!text.contains("Quiet Harbour") && !text.contains("Tin Roof") && !text.contains("Low tide"))
        #expect(text.contains("results.hcontent_file") && text.contains("serverQuery") && text.contains("Posted against the tile's time_created: agrees to the minute"))
        #expect(text.contains("manifest equals the tile's hcontent_file: yes") && text.contains("result for the absent id: 9"))
        #expect(text.contains("preset base: found"))
        #expect(report.lines[0] == "Workshop shape check: 8 of 8 steps ok, 8 of at most 12 requests")
    }

    @Test func aChangedShapeAnIgnoredParameterAndAMissingPresetAreSaid() async throws {
        // Steam ignores the search text; no approved preset is listed.
        var table = CheckPages.table(withPreset: false, searchServed: { var query = CheckPages.search; query.searchText = ""; return query }())
        // The item page lost its description block.
        table[WorkshopCatalog.itemAddress(id: CheckPages.first.workshopID)] = WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now, omit: ["description"])
        let transport = CheckPages.transport(table)
        let report = await WorkshopShapeCheck.run(transport: transport, now: { Sample.now })
        #expect(!report.ok && report.requests == 7)
        let byName = Dictionary(uniqueKeysWithValues: report.steps.map { ($0.name, $0) })
        #expect(byName["browse: search, top rated"]?.ok == false)
        #expect(byName["browse: search, top rated"]?.notes.contains { $0.contains("Steam ignored searchtext") } == true)
        let item = try #require(byName["item page of the first result"])
        #expect(!item.ok && item.missing == ["description"] && item.problem?.hasPrefix("format-changed") == true)
        let preset = try #require(byName["item page of an approved preset"])
        #expect(preset.ok && preset.request == "not asked" && preset.notes.first?.contains("was not checked") == true)
        #expect(byName["browse: trend of the year, Approved and Everyone"]?.ok == true)
    }

    @Test func theCheckNeverSendsMoreThanItsLimit() async throws {
        let transport = CheckPages.transport(CheckPages.table())
        let report = await WorkshopShapeCheck.run(transport: transport, maximumRequests: 3, now: { Sample.now })
        #expect(transport.requests.count == 3 && report.requests == 3 && !report.ok)
        #expect(report.steps.last?.problem?.contains("limit of 3 requests") == true)
        // A limit above twelve is twelve.
        let capped = await WorkshopShapeCheck.run(transport: CheckPages.transport(CheckPages.table()), maximumRequests: 500, now: { Sample.now })
        #expect(capped.maximumRequests == 12)
        // A Steam that does not answer at all: every step fails, nothing crashes.
        let down = WorkshopMemoryTransport { _ in throw WorkshopCatalogError.unavailable("down") }
        let dark = await WorkshopShapeCheck.run(transport: down, now: { Sample.now })
        #expect(!dark.ok && dark.steps.allSatisfy { !$0.ok } && dark.requests == 4)
    }
}

// MARK: The commands

@Suite struct WorkshopCommandTests {
    static func harness(_ transport: WorkshopMemoryTransport) -> Harness {
        var harness = Harness()
        harness.environment.workshopTransport = transport
        harness.environment.now = { Sample.now }
        return harness
    }

    @Test func browsePrintsThePageAsJSON() async throws {
        let fresh = WorkshopFilter.defaults.query(ageGateConfirmed: false)
        var stored = fresh
        stored.sort = .topRated
        stored.excludedTags = ["Application", "Asset", "Questionable", "Mature", "Anime", "Unspecified"]
        var searched = fresh
        searched.sort = .mostRecent
        searched.page = 2
        searched.searchText = "\"tin roof\""
        searched.requiredTags = ["Approved"]
        searched.excludedTags.append("MMD")
        let transport = pagesTransport([
            fresh.address(): WorkshopSamplePages.browsePage(query: fresh, items: Sample.tiles, totalCount: 91),
            stored.address(): WorkshopSamplePages.browsePage(query: stored, items: [Sample.tiles[0]], totalCount: 1),
            searched.address(): WorkshopSamplePages.browsePage(query: searched, items: [CheckPages.second], totalCount: 31, served: { var query = searched; query.page = 1; return query }()),
        ])
        let harness = Self.harness(transport)
        defer { harness.scratch.remove() }
        let result = await harness.run("workshop", "browse", "--json")
        #expect(result.exitCode == LibraryCLI.exitSuccess && result.errorOutput.isEmpty)
        let page = try JSONDecoder().decode(WorkshopBrowsePage.self, from: Data(result.output.utf8))
        #expect(page.items == Sample.tiles && page.totalCount == 91 && page.query == fresh && page.address == fresh.address())
        // No library was opened for it.
        #expect(!exists(harness.scratch.sub("library")))

        // The text form; the options; an ignored parameter ends with exit code 2.
        let text = await harness.run("workshop", "browse", "--sort", "most_recent", "--page", "2", "--search", "tin roof", "--exact", "--require", "Approved", "--exclude", "MMD")
        #expect(text.exitCode == LibraryCLI.exitPartial)
        #expect(text.output.contains("3900000104") && text.output.contains("Tin Roof") && text.output.contains("note: Steam ignored p: asked \"2\", served \"1\""))

        // The stored filter of the library.
        let filter = try await harness.json("workshop", "filter", "--sort", "top_rated", "--off", "tags:Anime") as? [String: Any]
        #expect(filter?["sort"] as? String == "top_rated" && filter?["filtered"] as? Bool == true && filter?["ageGateConfirmed"] as? Bool == false)
        #expect(filter?["excludedTags"] as? [String] == stored.excludedTags && filter?["address"] as? String == stored.address())
        let fromLibrary = await harness.run("workshop", "browse", "--stored", "--json")
        #expect(try JSONDecoder().decode(WorkshopBrowsePage.self, from: Data(fromLibrary.output.utf8)).items == [Sample.tiles[0]])
        let reset = try await harness.json("workshop", "filter", "--reset", "--age-confirmed", "on") as? [String: Any]
        #expect(reset?["filtered"] as? Bool == false && reset?["ageGateConfirmed"] as? Bool == true && reset?["sort"] as? String == "top_rated")

        for bad in [["workshop"], ["workshop", "browse", "--sort", "bogus"], ["workshop", "browse", "--page", "1001"], ["workshop", "browse", "extra"],
                    ["workshop", "nothing"], ["workshop", "filter", "--on", "Anime"], ["workshop", "browse", "--presets-of", "x"]] {
            #expect(await harness.run(bad).exitCode == LibraryCLI.exitUsage, "\(bad)")
        }
    }

    @Test func itemPrintsTheDetailsAndSavesThemOnRequest() async throws {
        let gone = WorkshopSamplePages.fileDetailsReply([WorkshopFileDetails(workshopID: "3900000404", result: 9, fetchedAt: 0)])
        let transport = pagesTransport([
            WorkshopCatalog.itemAddress(id: "3900000101"): WorkshopSamplePages.itemPage(Sample.itemPage(), now: Sample.now),
            WorkshopCatalog.itemAddress(id: "3900000404"): WorkshopSamplePages.errorPage(),
            WorkshopCatalog.itemAddress(id: "3900000500"): "<html><body>a page of tomorrow</body></html>",
            WorkshopCatalog.authorAddress(steamID: Sample.creator, page: 2): WorkshopSamplePages.authorPage(Sample.authorPage()),
        ], api: { request in
            if request.form.contains(where: { $0.value == "3900000404" }) { return Data(gone.utf8) }
            throw WorkshopCatalogError.unavailable("api down")
        })
        let harness = Self.harness(transport)
        defer { harness.scratch.remove() }
        let result = await harness.run("workshop", "item", "https://steamcommunity.com/sharedfiles/filedetails/?id=3900000101", "--json", "--save")
        #expect(result.exitCode == LibraryCLI.exitSuccess && result.errorOutput.isEmpty)
        let details = try JSONDecoder().decode(WorkshopItemDetails.self, from: Data(result.output.utf8))
        #expect(details.workshopID == "3900000101" && details.source == .page && details.title == "Quiet Harbour" && details.previews.count == 3)
        #expect(details.descriptionText == "Low tide at dusk.\nThe lamps can be switched off.")
        let store = try makeStore(harness.scratch)
        #expect(try store.metadata(workshopID: "3900000101")?.title == "Quiet Harbour")
        #expect(try store.metadata(workshopID: "3900000101")?.numChildren == 12)

        let text = await harness.run("workshop", "item", "3900000101")
        #expect(text.output.contains("title: Quiet Harbour") && text.output.contains("  Low tide at dusk.") && text.output.contains("(rounded by the page)"))

        // A removed file: exit 3, and with --save the library remembers result 9.
        let removed = await harness.run("workshop", "item", "3900000404", "--save")
        #expect(removed.exitCode == LibraryCLI.exitNotFound && removed.errorOutput.contains("gone:"))
        #expect(try store.metadata(workshopID: "3900000404")?.result == 9)
        // A page in a shape of tomorrow, and no API: exit 8.
        let changed = await harness.run("workshop", "item", "3900000500", "--json")
        #expect(changed.exitCode == LibraryCLI.exitFormatChanged && changed.output.isEmpty && changed.errorOutput.contains("format-changed: item page"))
        // No page at all: the network's exit code.
        #expect(await harness.run("workshop", "item", "3900000600").exitCode == LibraryCLI.exitNetwork)
        #expect(await harness.run("workshop", "item").exitCode == LibraryCLI.exitUsage)
        #expect(await harness.run("workshop", "item", "abc").exitCode == LibraryCLI.exitUsage)

        let author = try await harness.json("workshop", "author", Sample.creator, "--page", "2") as? [String: Any]
        #expect(author?["authorName"] as? String == "Harbour Lights" && author?["totalCount"] as? Int == 87 && (author?["items"] as? [Any])?.count == 2)
        #expect(await harness.run("workshop", "author", "harbourlights").exitCode == LibraryCLI.exitFailure)
    }

    @Test func parseReadsASavedPageWithoutAnyRequest() async throws {
        let transport = pagesTransport([:])
        let harness = Self.harness(transport)
        defer { harness.scratch.remove() }
        let query = WorkshopFilter.defaults.query(ageGateConfirmed: false)
        let browse = harness.file("browse.html", WorkshopSamplePages.browsePage(query: query, items: Sample.tiles, totalCount: 91))
        let item = harness.file("item.html", handWrittenItemPage)
        let author = harness.file("author.html", WorkshopSamplePages.authorPage(Sample.authorPage()))
        let parsed = await harness.run("workshop", "parse", "browse", browse, "--json")
        #expect(try JSONDecoder().decode(WorkshopBrowsePage.self, from: Data(parsed.output.utf8)).items == Sample.tiles)
        // Read against another query, the difference is named.
        #expect(await harness.run("workshop", "parse", "browse", browse, "--sort", "top_rated").output.contains("differs in browsesort"))
        let details = await harness.run("workshop", "parse", "item", item, "--id", "3900000555")
        #expect(details.output.contains("3900000555 Kelp & Glass") && details.output.contains("required: 3900000500"))
        #expect(await harness.run("workshop", "parse", "item", item, "--id", "3900000556").exitCode == LibraryCLI.exitFormatChanged)
        #expect(await harness.run("workshop", "parse", "item", item).exitCode == LibraryCLI.exitUsage)
        #expect(await harness.run("workshop", "parse", "author", author).output.contains("Harbour Lights (id/harbourlights): 87 files"))
        #expect(await harness.run("workshop", "parse", "author", browse).exitCode == LibraryCLI.exitFormatChanged)
        #expect(await harness.run("workshop", "parse", "browse", harness.scratch.sub("input/none.html").path).exitCode == LibraryCLI.exitNotFound)
        #expect(transport.requests.isEmpty)
    }

    @Test func checkRunsTheShapeCheckAndSavesThePagesWhenAsked() async throws {
        let transport = CheckPages.transport(CheckPages.table())
        let harness = Self.harness(transport)
        defer { harness.scratch.remove() }
        let folder = harness.scratch.sub("pages")
        let result = await harness.run("workshop", "check", "--json", "--save-pages", folder.path)
        #expect(result.exitCode == LibraryCLI.exitSuccess)
        let report = try JSONDecoder().decode(WorkshopShapeReport.self, from: Data(result.output.utf8))
        #expect(report.ok && report.requests == 8)
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(saved.count == 16 && saved.first == "01-page.html" && saved.contains("07-page.html") && saved.contains("08-api.json.request.txt"))
        #expect(readText(folder.appendingPathComponent("01-page.html.request.txt")) == "GET " + CheckPages.base.address() + "\n")
        // No library is opened by the check.
        #expect(!exists(harness.scratch.sub("library")))

        // A check that finds a problem ends with exit code 2 and says where; one that reaches nothing, with 5.
        var table = CheckPages.table()
        table[WorkshopCatalog.authorAddress(steamID: Sample.creator)] = "<html></html>"
        var failingHarness = harness
        failingHarness.environment.workshopTransport = CheckPages.transport(table)
        let failing = await failingHarness.run("workshop", "check", "--requests", "12", "--pace", "1.5")
        #expect(failing.exitCode == LibraryCLI.exitPartial && failing.output.contains("FAILED author page of the first result"))
        var darkHarness = harness
        darkHarness.environment.workshopTransport = WorkshopMemoryTransport { _ in throw WorkshopCatalogError.unavailable("down") }
        #expect(await darkHarness.run("workshop", "check").exitCode == LibraryCLI.exitNetwork)
        for bad in [["workshop", "check", "--requests", "13"], ["workshop", "check", "--pace", "1"], ["workshop", "check", "now"]] {
            #expect(await harness.run(bad).exitCode == LibraryCLI.exitUsage, "\(bad)")
        }
    }
}
