import Foundation

// The web requests of the Workshop catalogue (increment 11 contract, rule 6, as 1.1.0 changes it).
//
// Everything the catalogue asks of Steam goes through `WorkshopTransport`. The real one,
// `WorkshopNetworkTransport`, is the only code of the catalogue that touches the network: signed
// out, without a cookie store, GET `steamcommunity.com`, POST `api.steampowered.com`, pictures from
// the three named picture hosts, a 20 s limit, four attempts on 429 and 5xx, 16 MiB a page and
// 8 MiB a picture, and a redirect to a sign-in host is an error that is never followed.
//
// Two lanes (1.1.0, the Workshop's speed):
// - pages and API: at most one start a second (retries and redirects count), in the order of their
//   priority (interactive, visible, prefetch, revalidate), then of their asking;
// - pictures: at most `picturesPerHost` (6) in flight per picture host, no pacing by the second,
//   in the order of their priority; after a 429 or 5xx from a host, one at a time and one a second
//   to that host for `pictureThrottleSeconds` (60), and not before its `Retry-After`.
// A request whose task is cancelled before its turn sends nothing and is not counted. A picture
// asked with `firstFrame` is read with `Range` requests of 64 KiB (then 128, 256, … KiB, at most
// 2 MiB in all) until a GIF's first frame is complete, and comes back cut behind it; a host that
// ignores `Range` is read until the first frame is complete and the transfer is then stopped.
// `WorkshopMemoryTransport` answers inside the process, for tests.

/// What can go wrong between the catalogue and Steam's public pages.
public enum WorkshopCatalogError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    /// A page arrived and does not have the shape the parser knows.
    case formatChanged(String)
    /// No usable reply: the network, an HTTP error, an empty page, a reply that is too large.
    case unavailable(String)
    /// Steam answered with a redirect to a sign-in page. It was not followed.
    case signInRequired(String)
    /// The request is not one rule 6 allows (another host, not https, the request budget is used up).
    case refused(String)
    /// The keyless API answers result 9 for the id: removed from the Workshop, or hidden.
    case gone(String)
    /// The input cannot be used (not a Workshop id, not a Steam id, an item of another application).
    case invalid(String)

    public static let formatChangedText = "Steam изменил формат страницы Мастерской"
    public static let unavailableText = "Серверы Мастерской Steam недоступны"
    public static let goneText = "удалено из Мастерской или скрыто"
    public static let signInText = "Steam показывает эту страницу только после входа в аккаунт"

    /// One word per case; `format-changed` is the contract's.
    public var code: String {
        switch self {
        case .formatChanged: return "format-changed"
        case .unavailable: return "unavailable"
        case .signInRequired: return "sign-in"
        case .refused: return "refused"
        case .gone: return "gone"
        case .invalid: return "invalid"
        }
    }

    /// The technical detail, in English (for logs and the command line).
    public var detail: String {
        switch self {
        case .formatChanged(let text), .unavailable(let text), .signInRequired(let text), .refused(let text), .invalid(let text): return text
        case .gone(let id): return "Workshop file \(id) is removed or hidden (result 9)"
        }
    }

    /// The words for the window.
    public var russianText: String {
        switch self {
        case .formatChanged: return WorkshopCatalogError.formatChangedText
        case .unavailable: return WorkshopCatalogError.unavailableText
        case .signInRequired: return WorkshopCatalogError.signInText
        case .gone: return WorkshopCatalogError.goneText
        case .refused(let text): return "Запрос не разрешён: \(text)"
        case .invalid(let text): return text
        }
    }

    public var description: String { "\(code): \(detail)" }
    public var errorDescription: String? { description }
}

/// One request of the catalogue. There are three kinds and no other.
public struct WorkshopRequest: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable {
        /// GET of a public page of the community site.
        case page
        /// POST of form fields to the keyless Web API.
        case api
        /// GET of a picture from a picture host.
        case picture
    }

    public struct Field: Sendable, Equatable {
        public var name: String
        public var value: String

        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    public var kind: Kind
    public var url: URL
    /// The form fields of an `api` request, in order; empty otherwise.
    public var form: [Field]
    /// Fewer attempts on 429 and 5xx than the transport's four, for a request whose failure has
    /// another way (the item page of the details, which fall back to the API). Nil: the transport's.
    public var maximumAttempts: Int?
    /// Which request goes first while several wait for their lane.
    public var priority: Priority
    /// A picture is wanted only up to the end of its first frame (see the head of this file).
    public var firstFrame: Bool

    /// Lower goes first. Pages and the API use `interactive`, `prefetch` and `revalidate`;
    /// pictures `interactive` (the details' large picture), `visible` and `prefetch`.
    public enum Priority: Int, Sendable, Codable, Comparable, CaseIterable {
        /// What he waits for now: the page he opened, the item he selected, its large picture.
        case interactive = 0
        /// Pictures of the tiles he sees.
        case visible = 1
        /// What he may look at next: the next page, the rest of the page's pictures, an item
        /// the pointer rests on.
        case prefetch = 2
        /// Asking again for something already shown from the cache.
        case revalidate = 3

        public static func < (left: Priority, right: Priority) -> Bool { left.rawValue < right.rawValue }
    }

    public init(kind: Kind, url: URL, form: [Field] = [], maximumAttempts: Int? = nil, priority: Priority = .interactive, firstFrame: Bool = false) {
        self.kind = kind
        self.url = url
        self.form = form
        self.maximumAttempts = maximumAttempts
        self.priority = priority
        self.firstFrame = firstFrame
    }

    public var method: String { kind == .api ? "POST" : "GET" }
}

/// Carries a request to Steam and returns the body of a 200 reply. Everything else is thrown as a
/// `WorkshopCatalogError` (or `CancellationError` when the caller's task was cancelled).
public protocol WorkshopTransport: Sendable {
    func send(_ request: WorkshopRequest) async throws -> Data
}

/// Which addresses a request, and a redirect of it, may name.
public struct WorkshopRequestRules: Sendable, Equatable {
    public var communityHost = "steamcommunity.com"
    public var apiHost = "api.steampowered.com"
    /// A picture comes over https from a host that is one of these or ends in "." plus one of them.
    public var pictureHostSuffixes = ["steamusercontent.com", "steamstatic.com", "akamaihd.net"]

    public init() {}

    public func isPictureHost(_ host: String) -> Bool {
        let host = host.lowercased()
        return pictureHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// True for an https address on a picture host.
    public func isPictureAddress(_ text: String) -> Bool {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", let host = url.host else { return false }
        return isPictureHost(host)
    }

    func hostIsAllowed(_ url: URL, for kind: WorkshopRequest.Kind) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), url.user == nil, url.password == nil else { return false }
        if let port = url.port, port != 443 { return false }
        switch kind {
        case .page: return host == communityHost
        case .api: return host == apiHost
        case .picture: return isPictureHost(host)
        }
    }

    /// Throws `.refused` for a request that is not one of the three allowed kinds of address.
    public func check(_ request: WorkshopRequest) throws {
        guard hostIsAllowed(request.url, for: request.kind) else {
            throw WorkshopCatalogError.refused("\(request.kind.rawValue) request to \(request.url.host ?? "no host") over \(request.url.scheme ?? "no scheme")")
        }
        if request.kind != .api, !request.form.isEmpty {
            throw WorkshopCatalogError.refused("a \(request.kind.rawValue) request carries no form fields")
        }
    }

    /// A sign-in address of Steam: the login host, or a login path on any host.
    public static func isSignIn(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if host.split(separator: ".").first == "login" { return true }
        let first = url.path.split(separator: "/").first.map { $0.lowercased() } ?? ""
        return ["login", "openid", "mobilelogin", "oauth"].contains(first)
    }

    enum RedirectVerdict: Equatable {
        case follow
        case signIn
        case foreign
    }

    func verdict(onRedirectTo target: URL, of kind: WorkshopRequest.Kind) -> RedirectVerdict {
        if WorkshopRequestRules.isSignIn(target) { return .signIn }
        return hostIsAllowed(target, for: kind) ? .follow : .foreign
    }
}

/// The real transport. See the head of this file for what it obeys.
public final class WorkshopNetworkTransport: WorkshopTransport {
    public struct Configuration: Sendable {
        public var rules = WorkshopRequestRules()
        /// A generic browser name; nothing of this Mac or its owner is in it.
        public var userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        public var acceptLanguage = "en"
        /// Seconds for one attempt, from its start to the last byte.
        public var requestTimeout: Double = 20
        /// The shortest time between the starts of two page or API requests.
        public var pacingSeconds: Double = 1.0
        /// The shortest time between the starts of two picture requests to one host. 0 since 1.1.0:
        /// pictures are bounded by `picturesPerHost` instead (the live shape check sets 1.5).
        public var picturePacingSeconds: Double = 0
        /// Picture requests in flight to one picture host at most.
        public var picturesPerHost = 6
        /// After a 429 or 5xx from a picture host: this long one request at a time, ...
        public var pictureThrottleSeconds: Double = 60
        /// ... and their starts this far apart.
        public var throttledPictureInterval: Double = 1
        /// The first `Range` of a picture asked with `firstFrame`; each further one is twice the last.
        public var firstFrameChunkBytes = 64 * 1024
        /// A GIF's first frame that is not complete in this many bytes is an error.
        public var firstFrameMaximumBytes = 2 * 1024 * 1024
        /// Attempts per request, the first one included. Only 429 and 5xx are tried again.
        public var maximumAttempts = 4
        /// The wait before the second attempt; it doubles for every further one.
        public var backoffSeconds: Double = 2.0
        public var maximumBackoffSeconds: Double = 60
        public var maximumPageBytes = 16 * 1024 * 1024
        public var maximumPictureBytes = 8 * 1024 * 1024
        /// When set, the transport refuses every request after this many attempts were started
        /// (the live shape check runs with 12).
        public var requestBudget: Int?
        /// Makes the configuration of the session. Replaceable for tests (a `URLProtocol` stub).
        public var makeSessionConfiguration: @Sendable (Configuration) -> URLSessionConfiguration = { configuration in
            let session = URLSessionConfiguration.ephemeral
            session.httpCookieStorage = nil
            session.httpShouldSetCookies = false
            session.httpCookieAcceptPolicy = .never
            session.urlCredentialStorage = nil
            session.urlCache = nil
            session.requestCachePolicy = .reloadIgnoringLocalCacheData
            session.timeoutIntervalForRequest = configuration.requestTimeout
            session.timeoutIntervalForResource = configuration.requestTimeout
            return session
        }
        /// Waits. Replaceable for tests.
        public var sleep: @Sendable (Double) async -> Void = { seconds in
            guard seconds > 0 else { return }
            try? await Task.sleep(for: .milliseconds(Int((seconds * 1000).rounded(.up))))
        }
        public var now: @Sendable () -> Date = { Date() }

        public init() {}
    }

    /// Hands out the starts of the requests of one lane: at most `capacity` in flight, starts at
    /// least `interval` apart, the most urgent waiting request first (then the one that asked
    /// first). A waiting request whose task is cancelled leaves without a start. While throttled
    /// (after a 429 or 5xx) the lane takes one at a time and `throttledInterval` between starts,
    /// and none before the server's `Retry-After`.
    actor StartGate {
        private struct Waiter {
            let ticket: UInt64
            let priority: Int
            let continuation: CheckedContinuation<Void, Error>
        }

        private let capacity: Int
        private let interval: Double
        private let throttledInterval: Double
        private let now: @Sendable () -> Date
        private let sleep: @Sendable (Double) async -> Void
        private var waiting: [Waiter] = []
        private var nextTicket: UInt64 = 0
        private var inFlight = 0
        private var lastStart: Date?
        private var notBefore: Date?
        private var throttledUntil: Date?
        private var wakeScheduled = false
        /// The most requests that were in flight at once (tests).
        private(set) var peakInFlight = 0
        /// How many starts were handed out.
        private(set) var granted = 0

        init(capacity: Int, interval: Double, throttledInterval: Double = 1, now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Double) async -> Void) {
            self.capacity = max(1, capacity)
            self.interval = max(0, interval)
            self.throttledInterval = max(0, throttledInterval)
            self.now = now
            self.sleep = sleep
        }

        /// Waits for a start. Throws `CancellationError` when the caller's task is cancelled first.
        func acquire(priority: Int) async throws {
            try Task.checkCancellation()
            let ticket = nextTicket
            nextTicket += 1
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    waiting.append(Waiter(ticket: ticket, priority: priority, continuation: continuation))
                    pump()
                }
            } onCancel: {
                Task { await self.leave(ticket) }
            }
        }

        /// The request that got a start has ended.
        func release() {
            inFlight = max(0, inFlight - 1)
            pump()
        }

        /// A 429 or 5xx: one at a time for `seconds`, nothing before `retryAfter` seconds from now.
        func throttle(for seconds: Double, retryAfter: Double?) {
            let moment = now()
            throttledUntil = moment.addingTimeInterval(max(0, seconds))
            if let retryAfter, retryAfter > 0 {
                let until = moment.addingTimeInterval(min(retryAfter, 60))
                notBefore = max(notBefore ?? until, until)
            }
        }

        var isThrottled: Bool { throttledUntil.map { now() < $0 } ?? false }
        var waitingCount: Int { waiting.count }

        private func leave(_ ticket: UInt64) {
            guard let index = waiting.firstIndex(where: { $0.ticket == ticket }) else { return }
            waiting.remove(at: index).continuation.resume(throwing: CancellationError())
            pump()
        }

        private func pump() {
            while let best = waiting.indices.min(by: { (waiting[$0].priority, waiting[$0].ticket) < (waiting[$1].priority, waiting[$1].ticket) }) {
                let moment = now()
                let throttled = throttledUntil.map { moment < $0 } ?? false
                let limit = throttled ? 1 : capacity
                let gap = throttled ? max(interval, throttledInterval) : interval
                guard inFlight < limit else { return }
                var ready = lastStart.map { $0.addingTimeInterval(gap) } ?? moment
                if let notBefore, notBefore > ready { ready = notBefore }
                guard moment >= ready else {
                    wake(after: ready.timeIntervalSince(moment))
                    return
                }
                let waiter = waiting.remove(at: best)
                inFlight += 1
                peakInFlight = max(peakInFlight, inFlight)
                granted += 1
                lastStart = moment
                waiter.continuation.resume()
            }
        }

        private func wake(after seconds: Double) {
            guard !wakeScheduled else { return }
            wakeScheduled = true
            let sleep = self.sleep
            Task {
                await sleep(max(seconds, 0.001))
                self.woke()
            }
        }

        private func woke() {
            wakeScheduled = false
            pump()
        }
    }

    /// Counts the attempts that were started, against `requestBudget`.
    actor RequestCounter {
        private(set) var started = 0

        func take(budget: Int?) throws {
            if let budget, started >= budget {
                throw WorkshopCatalogError.refused("the request budget of \(budget) is used up")
            }
            started += 1
        }
    }

    /// One gate per picture host, made when the host is first asked.
    final class PictureGates: @unchecked Sendable {
        private let lock = NSLock()
        private var gates: [String: StartGate] = [:]
        private let make: @Sendable () -> StartGate

        init(make: @escaping @Sendable () -> StartGate) {
            self.make = make
        }

        func gate(for host: String) -> StartGate {
            lock.withLock {
                if let gate = gates[host] { return gate }
                let gate = make()
                gates[host] = gate
                return gate
            }
        }
    }

    public let configuration: Configuration
    private let session: URLSession
    private let pictureSession: URLSession
    private let receiver = BoundedReceiver()
    private let pictureReceiver = BoundedReceiver()
    /// The lane of pages and API requests.
    let pageGate: StartGate
    let pictureGates: PictureGates
    private let counter = RequestCounter()

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        session = URLSession(configuration: configuration.makeSessionConfiguration(configuration), delegate: receiver, delegateQueue: nil)
        let pictures = configuration.makeSessionConfiguration(configuration)
        pictures.httpMaximumConnectionsPerHost = max(1, configuration.picturesPerHost)
        pictureSession = URLSession(configuration: pictures, delegate: pictureReceiver, delegateQueue: nil)
        pageGate = StartGate(capacity: Int.max, interval: configuration.pacingSeconds, throttledInterval: configuration.pacingSeconds,
                             now: configuration.now, sleep: configuration.sleep)
        let perHost = configuration.picturesPerHost
        let pacing = configuration.picturePacingSeconds
        let throttled = configuration.throttledPictureInterval
        let now = configuration.now
        let sleep = configuration.sleep
        pictureGates = PictureGates { StartGate(capacity: perHost, interval: pacing, throttledInterval: throttled, now: now, sleep: sleep) }
    }

    deinit {
        session.finishTasksAndInvalidate()
        pictureSession.finishTasksAndInvalidate()
    }

    /// How many attempts were started so far (every retry and every `Range` part counts).
    public var startedRequests: Int {
        get async { await counter.started }
    }

    static func formBody(_ fields: [WorkshopRequest.Field]) -> Data {
        WorkshopClient.formBody(fields.map { ($0.name, $0.value) })
    }

    func urlRequest(for request: WorkshopRequest) throws -> URLRequest {
        try configuration.rules.check(request)
        var result = URLRequest(url: request.url)
        result.httpMethod = request.method
        result.timeoutInterval = configuration.requestTimeout
        result.cachePolicy = .reloadIgnoringLocalCacheData
        result.httpShouldHandleCookies = false
        result.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        result.setValue(configuration.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        if request.kind == .api {
            result.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            result.httpBody = WorkshopNetworkTransport.formBody(request.form)
        }
        return result
    }

    private enum Attempt {
        case success(Data, HTTPURLResponse)
        case retry(after: Double?, reason: String)
        /// Steam answered with a redirect that the rules allow. It was not followed inside the
        /// transfer: the target is asked for as a request of its own, paced and counted.
        case redirect(URL)
        case failure(Error)
    }

    /// How many redirects one request may pass through.
    static let maximumRedirects = 3

    private func attempt(_ urlRequest: URLRequest, of request: WorkshopRequest, accept: Set<Int>, enough: (@Sendable (Data) -> Bool)?) async -> Attempt {
        let what = "\(request.kind.rawValue) \(request.url.host ?? "")\(request.url.path)"
        let picture = request.kind == .picture
        let limit = picture ? configuration.maximumPictureBytes : configuration.maximumPageBytes
        let rules = configuration.rules
        let kind = request.kind
        do {
            // No redirect is followed by the session itself: it would be a second request that
            // the lane and the budget never saw.
            let (data, response) = try await (picture ? pictureReceiver : receiver)
                .fetch(urlRequest, limit: limit, allowRedirect: { _ in false }, enough: enough, in: picture ? pictureSession : session)
            guard let http = response as? HTTPURLResponse else { return .failure(WorkshopCatalogError.unavailable("\(what): no HTTP reply")) }
            if accept.contains(http.statusCode) { return .success(data, http) }
            switch http.statusCode {
            case 429, 500...599:
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                return .retry(after: retryAfter, reason: "\(what): HTTP \(http.statusCode)")
            default:
                return .failure(WorkshopCatalogError.unavailable("\(what): HTTP \(http.statusCode)"))
            }
        } catch let refused as BoundedReceiver.RedirectRefused {
            switch rules.verdict(onRedirectTo: refused.target, of: kind) {
            case .signIn:
                return .failure(WorkshopCatalogError.signInRequired("\(what): Steam redirects to its sign-in page (\(refused.target.host ?? "")); not followed"))
            case .foreign:
                return .failure(WorkshopCatalogError.refused("\(what): a redirect to \(refused.target.host ?? "another address") is not followed"))
            case .follow:
                return .redirect(refused.target)
            }
        } catch let error as BoundedReceiver.TooLarge {
            return .failure(WorkshopCatalogError.unavailable("\(what): the reply is larger than \(error.limit) bytes"))
        } catch is CancellationError {
            return .failure(CancellationError())
        } catch let error as URLError where error.code == .cancelled {
            return .failure(CancellationError())
        } catch {
            return .failure(WorkshopCatalogError.unavailable("\(what): \(error.localizedDescription)"))
        }
    }

    /// The lane a request waits in.
    private func gate(for request: WorkshopRequest) -> StartGate {
        request.kind == .picture ? pictureGates.gate(for: request.url.host?.lowercased() ?? "") : pageGate
    }

    /// One request to an accepted reply: it waits for its lane, is tried again on 429 and 5xx, and
    /// follows an allowed redirect as a request of its own. `headers` are added to every attempt.
    private func exchange(_ request: WorkshopRequest, headers: [String: String] = [:], accept: Set<Int> = [200],
                          enough: (@Sendable (Data) -> Bool)? = nil) async throws -> (data: Data, response: HTTPURLResponse) {
        var current = request
        func prepared(_ request: WorkshopRequest) throws -> URLRequest {
            var result = try urlRequest(for: request)
            for (name, value) in headers { result.setValue(value, forHTTPHeaderField: name) }
            return result
        }
        var outgoing = try prepared(current)
        var redirects = 0
        // Never more attempts than the rule's; a request may ask for fewer.
        let attempts = max(1, min(configuration.maximumAttempts, request.maximumAttempts ?? configuration.maximumAttempts))
        var attemptNumber = 0
        while true {
            attemptNumber += 1
            let lane = gate(for: current)
            try await lane.acquire(priority: current.priority.rawValue)
            do {
                try await counter.take(budget: configuration.requestBudget)
            } catch {
                await lane.release()
                throw error
            }
            let outcome = await attempt(outgoing, of: current, accept: accept, enough: enough)
            await lane.release()
            switch outcome {
            case .success(let data, let response):
                return (data, response)
            case .failure(let error):
                throw error
            case .redirect(let target):
                redirects += 1
                guard redirects <= WorkshopNetworkTransport.maximumRedirects else {
                    throw WorkshopCatalogError.unavailable("\(request.kind.rawValue) \(request.url.host ?? "")\(request.url.path): more than \(WorkshopNetworkTransport.maximumRedirects) redirects")
                }
                // The same kind of request to the address Steam named (the rules were asked about
                // it already and are asked again here). It waits its turn like any request; a
                // redirect is not a failed attempt.
                current.url = target
                outgoing = try prepared(current)
                attemptNumber -= 1
                try Task.checkCancellation()
            case .retry(let after, let reason):
                if current.kind == .picture {
                    await lane.throttle(for: configuration.pictureThrottleSeconds, retryAfter: after)
                }
                guard attemptNumber < attempts else {
                    throw WorkshopCatalogError.unavailable("\(reason) (after \(attemptNumber) attempts)")
                }
                let backoff = configuration.backoffSeconds * pow(2, Double(attemptNumber - 1))
                await configuration.sleep(min(configuration.maximumBackoffSeconds, max(backoff, after ?? 0)))
                try Task.checkCancellation()
            }
        }
    }

    public func send(_ request: WorkshopRequest) async throws -> Data {
        if request.kind == .picture, request.firstFrame { return try await firstFrame(request) }
        return try await exchange(request).data
    }

    /// `Content-Range: bytes <first>-<last>/<total or *>`.
    struct ContentRange: Equatable {
        var first: Int
        var last: Int
        var total: Int?

        init?(_ text: String?) {
            guard let text = text?.trimmingCharacters(in: .whitespaces).lowercased(), text.hasPrefix("bytes ") else { return nil }
            let parts = text.dropFirst(6).split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let bounds = parts[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard bounds.count == 2, bounds.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }), let first = Int(bounds[0]), let last = Int(bounds[1]), last >= first else { return nil }
            self.first = first
            self.last = last
            total = parts[1] == "*" ? nil : Int(parts[1])
            if let total, total <= last { return nil }
        }

        var length: Int { last - first + 1 }
    }

    /// A picture up to the end of its first frame (see the head of this file). A picture that is
    /// not a GIF comes whole: the rest after the first part in one more request.
    private func firstFrame(_ request: WorkshopRequest) async throws -> Data {
        let what = "picture \(request.url.host ?? "")\(request.url.path)"
        let chunk = max(1024, configuration.firstFrameChunkBytes)
        let ceiling = max(chunk, configuration.firstFrameMaximumBytes)
        let enough: @Sendable (Data) -> Bool = { data in
            if case .complete = GIFFirstFrame.scan(data) { return true }
            return false
        }
        var collected = Data()
        var step = chunk
        var whole = false
        while true {
            let start = collected.count
            let range = "bytes=\(start)-\(start + step - 1)"
            let reply = try await exchange(request, headers: ["Range": range], accept: [200, 206], enough: whole ? nil : enough)
            if reply.response.statusCode == 200 {
                // The host does not answer ranges (or sent everything): the whole body, read up to
                // the end of a GIF's first frame when it is one.
                guard start == 0 else { throw WorkshopCatalogError.unavailable("\(what): the host answered a later range with the whole picture") }
                return GIFFirstFrame.cut(reply.data) ?? reply.data
            }
            guard let parts = ContentRange(reply.response.value(forHTTPHeaderField: "Content-Range")), parts.first == start, parts.length == reply.data.count else {
                throw WorkshopCatalogError.unavailable("\(what): a partial reply whose Content-Range does not fit what was asked")
            }
            collected.append(reply.data)
            if let total = parts.total, collected.count >= total { return GIFFirstFrame.cut(collected) ?? collected }
            if !whole {
                switch GIFFirstFrame.scan(collected) {
                case .complete:
                    return GIFFirstFrame.cut(collected)!
                case .needsMore:
                    guard collected.count < ceiling else {
                        throw WorkshopCatalogError.unavailable("\(what): the first frame does not end within \(ceiling) bytes")
                    }
                    step = min(step * 2, ceiling - collected.count)
                    continue
                case .notGIF, .malformed:
                    whole = true
                }
            }
            // Not a GIF (or one that cannot be followed): the rest in one request.
            guard let total = parts.total else {
                throw WorkshopCatalogError.unavailable("\(what): the host does not say how large the picture is")
            }
            guard total <= configuration.maximumPictureBytes else {
                throw WorkshopCatalogError.unavailable("\(what): the reply is larger than \(configuration.maximumPictureBytes) bytes")
            }
            step = total - collected.count
        }
    }
}

/// A transport that answers inside the process. It applies the same address rules as the real
/// one, so a test also proves that the catalogue asks only for addresses rule 6 allows.
public final class WorkshopMemoryTransport: WorkshopTransport, @unchecked Sendable {
    public typealias Handler = @Sendable (WorkshopRequest) throws -> Data

    public let rules: WorkshopRequestRules
    private let lock = NSLock()
    private var recorded: [WorkshopRequest] = []
    private var handler: Handler

    public init(rules: WorkshopRequestRules = WorkshopRequestRules(), handler: @escaping Handler) {
        self.rules = rules
        self.handler = handler
    }

    /// Answers a request whose whole address is a key of `pages` with that text; any other
    /// request fails as unavailable.
    public convenience init(pages: [String: String]) {
        self.init { request in
            guard let page = pages[request.url.absoluteString] else {
                throw WorkshopCatalogError.unavailable("no page for \(request.url.absoluteString)")
            }
            return Data(page.utf8)
        }
    }

    /// Every request that was sent, in order (the refused ones included).
    public var requests: [WorkshopRequest] { lock.withLock { recorded } }

    public func setHandler(_ handler: @escaping Handler) {
        lock.withLock { self.handler = handler }
    }

    public func send(_ request: WorkshopRequest) async throws -> Data {
        let handler: Handler = lock.withLock {
            recorded.append(request)
            return self.handler
        }
        try Task.checkCancellation()
        try rules.check(request)
        return try handler(request)
    }
}
