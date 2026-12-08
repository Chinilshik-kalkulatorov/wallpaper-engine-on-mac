import Foundation

// The web requests of the Workshop catalogue (increment 11 contract, rule 6).
//
// Everything the catalogue asks of Steam goes through `WorkshopTransport`. The real one,
// `WorkshopNetworkTransport`, is the only code of the catalogue that touches the network: signed
// out, without a cookie store, GET `steamcommunity.com`, POST `api.steampowered.com`, pictures from
// the three named picture hosts, one request a second, a 20 s limit, four attempts on 429 and 5xx,
// 16 MiB a page and 8 MiB a picture, and a redirect to a sign-in host is an error that is never
// followed. `WorkshopMemoryTransport` answers inside the process, for tests.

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

    public init(kind: Kind, url: URL, form: [Field] = [], maximumAttempts: Int? = nil) {
        self.kind = kind
        self.url = url
        self.form = form
        self.maximumAttempts = maximumAttempts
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
        /// The shortest time between the starts of two requests, whatever their kind.
        public var pacingSeconds: Double = 1.0
        /// The same for a picture request. The contract's rule is one request a second for all;
        /// this stays 1 unless the coordinator decides otherwise.
        public var picturePacingSeconds: Double = 1.0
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

    /// Hands out the starts of requests: never two closer than the pacing, a page or API request
    /// before any waiting picture, pictures in the order they were asked for.
    actor Pacer {
        private var lastStart: Date?
        private var started = 0
        private var nextTicket: UInt64 = 0
        private var urgent: [UInt64] = []
        private var pictures: [UInt64] = []

        var startedCount: Int { started }

        private func leave(_ ticket: UInt64, picture: Bool) {
            if picture { pictures.removeAll { $0 == ticket } } else { urgent.removeAll { $0 == ticket } }
        }

        func acquire(picture: Bool, interval: Double, budget: Int?, now: @Sendable () -> Date, sleep: @Sendable (Double) async -> Void) async throws {
            let ticket = nextTicket
            nextTicket += 1
            if picture { pictures.append(ticket) } else { urgent.append(ticket) }
            while true {
                if Task.isCancelled {
                    leave(ticket, picture: picture)
                    throw CancellationError()
                }
                let moment = now()
                let ready = lastStart.map { $0.addingTimeInterval(max(0, interval)) } ?? moment
                let myTurn = picture ? (urgent.isEmpty && pictures.first == ticket) : (urgent.first == ticket)
                if myTurn, moment >= ready {
                    leave(ticket, picture: picture)
                    if let budget, started >= budget {
                        throw WorkshopCatalogError.refused("the request budget of \(budget) is used up")
                    }
                    lastStart = moment
                    started += 1
                    return
                }
                let untilReady = ready.timeIntervalSince(moment)
                await sleep(myTurn ? max(untilReady, 0.001) : max(untilReady, 0.02))
            }
        }
    }

    public let configuration: Configuration
    private let session: URLSession
    private let receiver = BoundedReceiver()
    private let pacer = Pacer()

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        session = URLSession(configuration: configuration.makeSessionConfiguration(configuration), delegate: receiver, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    /// How many attempts were started so far (every retry counts).
    public var startedRequests: Int {
        get async { await pacer.startedCount }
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
        case success(Data)
        case retry(after: Double?, reason: String)
        /// Steam answered with a redirect that the rules allow. It was not followed inside the
        /// transfer: the target is asked for as a request of its own, paced and counted.
        case redirect(URL)
        case failure(Error)
    }

    /// How many redirects one request may pass through.
    static let maximumRedirects = 3

    private func attempt(_ urlRequest: URLRequest, of request: WorkshopRequest) async -> Attempt {
        let what = "\(request.kind.rawValue) \(request.url.host ?? "")\(request.url.path)"
        let limit = request.kind == .picture ? configuration.maximumPictureBytes : configuration.maximumPageBytes
        let rules = configuration.rules
        let kind = request.kind
        do {
            // No redirect is followed by the session itself: it would be a second request within
            // the same second that the pacer and the budget never saw.
            let (data, response) = try await receiver.fetch(urlRequest, limit: limit, allowRedirect: { _ in false }, in: session)
            guard let http = response as? HTTPURLResponse else { return .failure(WorkshopCatalogError.unavailable("\(what): no HTTP reply")) }
            switch http.statusCode {
            case 200:
                return .success(data)
            case 429, 500...599:
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0) }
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

    public func send(_ request: WorkshopRequest) async throws -> Data {
        var urlRequest = try urlRequest(for: request)
        var redirects = 0
        let interval = request.kind == .picture ? configuration.picturePacingSeconds : configuration.pacingSeconds
        // Never more attempts than the rule's; a request may ask for fewer.
        let attempts = max(1, min(configuration.maximumAttempts, request.maximumAttempts ?? configuration.maximumAttempts))
        var attemptNumber = 0
        while true {
            attemptNumber += 1
            try await pacer.acquire(picture: request.kind == .picture, interval: interval, budget: configuration.requestBudget,
                                    now: configuration.now, sleep: configuration.sleep)
            switch await attempt(urlRequest, of: request) {
            case .success(let data):
                return data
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
                var next = request
                next.url = target
                urlRequest = try self.urlRequest(for: next)
                attemptNumber -= 1
                try Task.checkCancellation()
            case .retry(let after, let reason):
                guard attemptNumber < attempts else {
                    throw WorkshopCatalogError.unavailable("\(reason) (after \(attemptNumber) attempts)")
                }
                let backoff = configuration.backoffSeconds * pow(2, Double(attemptNumber - 1))
                await configuration.sleep(min(configuration.maximumBackoffSeconds, max(backoff, after ?? 0)))
                try Task.checkCancellation()
            }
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
