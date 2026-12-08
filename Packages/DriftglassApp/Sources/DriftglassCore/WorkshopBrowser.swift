import Foundation
import LibraryKit

// The tab «Мастерская»: the public Workshop pages of Wallpaper Engine on steamcommunity.com in a
// web view. Everything here is plain values and rules, so that it can be tested without a web
// view: which address may be shown, which hosts a page may load from, what the bar of an item
// page says, and what was stopped.
//
// The rules, in one place:
//   - only the scheme of the site (https);
//   - a page is shown only when it is one of the Workshop pages of application 431960 on
//     steamcommunity.com: its front page, the browse and search listings, the listing of one
//     author, and the page of an item or a collection;
//   - a page may load pictures, styles and scripts only from the hosts in `resourceHosts`;
//   - nothing that signs in is loaded: neither the sign-in hosts nor the sign-in paths;
//   - `steam://` links are never opened.

/// What an address is, for the tab «Мастерская».
public enum WorkshopAddress: Sendable, Equatable {
    public enum Outside: Sendable, Equatable {
        /// `http://`: only the secure scheme is shown.
        case notSecure
        /// Another scheme (`mailto:`, `javascript:`, `file:`, …).
        case otherScheme(String)
        /// Another host (the Steam store, a video site, a link in a description, …).
        case otherHost(String)
        /// steamcommunity.com, but no page of the Workshop of Wallpaper Engine.
        case otherPage
        /// A Workshop listing of another application.
        case otherApplication
    }

    /// The front page of the Workshop of Wallpaper Engine.
    case home
    /// A browse or search listing, or the Workshop files of one author.
    case browse
    /// The page of one Workshop file: a wallpaper or a collection (the address does not say which).
    case item(id: String)
    /// A sign-in host or path. Never loaded.
    case signIn
    /// A `steam://` link. Never opened.
    case steamLink
    case outside(Outside)

    /// True for the pages the tab shows.
    public var isAllowed: Bool {
        switch self {
        case .home, .browse, .item: return true
        case .signIn, .steamLink, .outside: return false
        }
    }

    public var itemID: String? {
        if case .item(let id) = self { return id }
        return nil
    }
}

/// The site the tab shows and the hosts its pages may load from: the one allow-list.
///
/// `scheme` is `https` for the real site. The self-test serves a stub of the same hosts through a
/// scheme of its own (a custom scheme handler, no network), and every rule holds for it unchanged.
public struct WorkshopSite: Sendable, Equatable {
    public enum HostRule: Sendable, Equatable {
        case exact(String)
        /// Every host below this domain (`cdn.fastly.steamstatic.com` for `steamstatic.com`),
        /// not the domain itself.
        case below(String)

        public func matches(_ host: String) -> Bool {
            switch self {
            case .exact(let name): return host == name
            case .below(let domain): return host.hasSuffix("." + domain) && host.count > domain.count + 1
            }
        }
    }

    public static let appID = SteamCommands.appID
    /// The host of the pages themselves.
    public static let pageHost = "steamcommunity.com"
    /// The hosts a Workshop page really loads its pictures, styles and scripts from. Found by
    /// looking at what the front page, a browse listing, an item page and a collection page of
    /// application 431960 name in their markup (2026-11-18, signed out): the pages themselves,
    /// Valve's static-file hosts (`cdn.fastly`, `community.fastly`, `shared.fastly`,
    /// `store.fastly`, `avatars.fastly`, `video.fastly`, `clan.fastly`.steamstatic.com and
    /// `store.steamstatic.com`; the name of the delivery network in the middle changes with the
    /// region, so the whole domain of static files is taken), and the host of the preview
    /// pictures. Everything else a page asks for is blocked: the store, the Web API, video
    /// sites, and the picture hosts authors link in their descriptions.
    public static let resourceHosts: [HostRule] = [
        .exact(pageHost),
        .below("steamstatic.com"),
        .exact("images.steamusercontent.com"),
    ]
    /// Hosts that exist to sign in or to pay.
    public static let signInHosts = ["login.steampowered.com", "checkout.steampowered.com"]
    /// Hosts of Valve on which the paths below sign in.
    public static let hostsWithSignInPaths: [HostRule] = [
        .exact(pageHost), .exact("steampowered.com"), .below("steampowered.com"), .exact("steamgames.com"), .below("steamgames.com"),
    ]
    /// First path components that sign in, or that only exist for a signed-in account (`/my/…`
    /// answers with a redirect to the sign-in page).
    public static let signInPaths = ["login", "openid", "oauth", "mobilelogin", "join", "my"]

    public var scheme: String

    public init(scheme: String = "https") {
        self.scheme = scheme.lowercased()
    }

    /// The front page of the Workshop of Wallpaper Engine: the most popular wallpapers of the
    /// week, the listings and the search field.
    public var home: URL {
        URL(string: "\(scheme)://\(WorkshopSite.pageHost)/app/\(WorkshopSite.appID)/workshop/") ?? URL(fileURLWithPath: "/")
    }

    /// The page of one Workshop file.
    public func itemAddress(_ id: String) -> URL {
        URL(string: "\(scheme)://\(WorkshopSite.pageHost)/sharedfiles/filedetails/?id=\(id)") ?? home
    }

    /// The address of a Workshop file as it is shared («Скопировать ссылку»): always https.
    public static func publicItemAddress(_ id: String) -> String {
        "https://\(pageHost)/sharedfiles/filedetails/?id=\(id)"
    }

    /// The Workshop files of Wallpaper Engine of one author (`profiles/<steam id>/myworkshopfiles`);
    /// nil for anything that is not a Steam id.
    public func authorFilesAddress(_ steamID: String) -> URL? {
        guard steamID.utf8.count == 17, steamID.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "\(scheme)://\(WorkshopSite.pageHost)/profiles/\(steamID)/myworkshopfiles/?appid=\(WorkshopSite.appID)")
    }

    /// A search of the Workshop for presets of a wallpaper: the listing of Wallpaper Engine with
    /// the tag «Preset» and the wallpaper's title as the search text. nil when no search can be
    /// formed (no title).
    public func presetSearchAddress(title: String) -> URL? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200 else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = WorkshopSite.pageHost
        components.path = "/workshop/browse/"
        components.queryItems = [URLQueryItem(name: "appid", value: WorkshopSite.appID), URLQueryItem(name: "searchtext", value: text),
                                 URLQueryItem(name: "requiredtags[]", value: "Preset")]
        return components.url
    }

    /// What Steam opens for «Отписаться в Steam…»: the item's page in the Steam client, where the
    /// owner unsubscribes himself. The application itself unsubscribes nothing.
    public static func steamClientItemAddress(_ id: String) -> URL? {
        guard WorkshopID.normalize(id) == id else { return nil }
        return URL(string: "steam://url/CommunityFilePage/\(id)")
    }

    static func host(of url: URL) -> String {
        var host = (url.host ?? "").lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        return host
    }

    /// The path of an address as lowercase components.
    static func components(of url: URL) -> [String] {
        url.path.split(separator: "/", omittingEmptySubsequences: true).map { $0.lowercased() }
    }

    static func query(_ name: String, of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// True for an address that signs in, whatever else it is.
    public func isSignIn(_ url: URL) -> Bool {
        let host = WorkshopSite.host(of: url)
        if WorkshopSite.signInHosts.contains(host) { return true }
        guard WorkshopSite.hostsWithSignInPaths.contains(where: { $0.matches(host) }) else { return false }
        guard let first = WorkshopSite.components(of: url).first else { return false }
        return WorkshopSite.signInPaths.contains(first)
    }

    /// What an address is. Only `home`, `browse` and `item` are ever loaded as a page.
    public func classify(_ url: URL) -> WorkshopAddress {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "steam" { return .steamLink }
        if scheme == "http", self.scheme == "https" { return isSignIn(url) ? .signIn : .outside(.notSecure) }
        guard scheme == self.scheme else { return .outside(.otherScheme(scheme)) }
        if isSignIn(url) { return .signIn }
        let host = WorkshopSite.host(of: url)
        guard host == WorkshopSite.pageHost else { return .outside(.otherHost(host)) }
        // No name and password in the address, and no port of its own.
        guard url.user == nil, url.password == nil, url.port == nil else { return .outside(.otherPage) }
        let path = WorkshopSite.components(of: url)
        let app = WorkshopSite.query("appid", of: url)
        switch path.count {
        case 3 where path[0] == "app" && path[2] == "workshop":
            return path[1] == WorkshopSite.appID ? .home : .outside(.otherApplication)
        case 2 where path[0] == "workshop" && path[1] == "browse":
            return app == WorkshopSite.appID ? .browse : .outside(.otherApplication)
        case 2 where (path[0] == "sharedfiles" || path[0] == "workshop") && path[1] == "filedetails":
            // One `id` only: Steam shows no item for an address that names two, and the bar
            // must not describe one the page does not show.
            let ids = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "id" } ?? []
            guard ids.count == 1, let id = ids[0].value.flatMap({ WorkshopID.normalize($0) }) else { return .outside(.otherPage) }
            return .item(id: id)
        case 3 where (path[0] == "id" || path[0] == "profiles") && path[2] == "myworkshopfiles":
            return app == WorkshopSite.appID ? .browse : .outside(.otherApplication)
        default:
            return .outside(.otherPage)
        }
    }

    /// True when a page may load a picture, a style, a script or a frame from this address.
    public func allowsResource(_ url: URL) -> Bool {
        guard (url.scheme ?? "").lowercased() == scheme, url.user == nil, url.password == nil, url.port == nil else { return false }
        if isSignIn(url) { return false }
        let host = WorkshopSite.host(of: url)
        return WorkshopSite.resourceHosts.contains { $0.matches(host) }
    }

    // MARK: The content rule list

    static func escaped(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\.[]()*+?^$|{}".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// The pattern of a rule list for everything on the hosts of one rule.
    func pattern(_ rule: HostRule) -> String {
        switch rule {
        case .exact(let name): return "^\(scheme)://\(WorkshopSite.escaped(name))/"
        case .below(let domain): return "^\(scheme)://([a-z0-9-]+\\.)+\(WorkshopSite.escaped(domain))/"
        }
    }

    /// The rules for WebKit (`WKContentRuleList`), made from the same lists: everything that goes
    /// to a network is blocked, the hosts of `resourceHosts` are let through under the scheme of
    /// the site, and the sign-in paths on the page host are blocked again. A rule list filter has
    /// no alternatives, so there is one rule per host and per path.
    ///
    /// WebKit matches the address as it is written, with its percent escapes (`/%6Cogin/` is not
    /// `/login/` to a filter), so a first path segment on the page host that carries an escape is
    /// blocked as a whole: no Workshop page needs one. Pages and frames are judged by `classify`
    /// and `allowsResource`, which read the path decoded.
    public var contentRules: [[String: Any]] {
        func rule(_ filter: String, _ action: String) -> [String: Any] {
            ["trigger": ["url-filter": filter], "action": ["type": action]]
        }
        var rules = [rule("^https?://", "block"), rule("^wss?://", "block")]
        if scheme != "https" { rules.append(rule("^\(scheme)://", "block")) }
        for host in WorkshopSite.resourceHosts { rules.append(rule(pattern(host), "ignore-previous-rules")) }
        for path in WorkshopSite.signInPaths {
            rules.append(rule("^\(scheme)://\(WorkshopSite.escaped(WorkshopSite.pageHost))/\(path)[/?#]", "block"))
            rules.append(rule("^\(scheme)://\(WorkshopSite.escaped(WorkshopSite.pageHost))/\(path)$", "block"))
        }
        rules.append(rule("^\(scheme)://\(WorkshopSite.escaped(WorkshopSite.pageHost))/[^/?#]*%", "block"))
        return rules
    }

    public var contentRulesJSON: String {
        guard let data = try? JSONSerialization.data(withJSONObject: contentRules, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The name the compiled rules are stored under: it changes with the rules, so a changed
    /// allow-list is never served from an older compilation.
    public var contentRulesIdentifier: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in contentRulesJSON.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return "driftglass-workshop-" + String(hash, radix: 16)
    }
}

/// What the tab stopped, counted where the application itself decides (navigations, windows,
/// downloads). Requests of a page for a picture or a script on another host are stopped by the
/// rule list inside WebKit, which reports nothing; no script of ours runs in the page to count
/// them.
public struct WorkshopBlockLog: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case signIn, steamLink, outsidePage, frame, newWindow, download
    }

    public private(set) var counts: [Kind: Int] = [:]
    /// Hosts of what was stopped, with how often. At most `hostLimit` different ones are kept.
    public private(set) var hosts: [String: Int] = [:]
    public static let hostLimit = 32
    static let otherHosts = "…"

    public init() {}

    public var total: Int { counts.values.reduce(0, +) }

    public mutating func note(_ kind: Kind, host: String?) {
        counts[kind, default: 0] += 1
        var name = DisplayText.clean((host ?? "").lowercased(), limit: 80)
        if name.isEmpty { return }
        if hosts[name] == nil, hosts.count >= WorkshopBlockLog.hostLimit { name = WorkshopBlockLog.otherHosts }
        hosts[name, default: 0] += 1
    }

    /// The hosts that were stopped most often first.
    public var hostList: [(host: String, count: Int)] {
        hosts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { ($0.key, $0.value) }
    }
}

/// What the Web API says about the file an item page shows.
public struct WorkshopFacts: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case wallpaper
        case collection
        /// A file of another application.
        case otherApplication
        /// The Web API answers "not found": hidden, for friends only, or removed.
        case unavailable
    }

    public var id: String
    public var kind: Kind
    public var title: String?
    /// `scene`, `video`, `web`, … as the Workshop tags say.
    public var itemKind: String?
    public var sizeBytes: Int64?

    public init(id: String, kind: Kind, title: String? = nil, itemKind: String? = nil, sizeBytes: Int64? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.itemKind = itemKind
        self.sizeBytes = sizeBytes
    }
}

/// Where the library stands towards the file of an item page.
public struct WorkshopPresence: Sendable, Equatable {
    /// The wallpaper's files are in the library.
    public var downloaded = false
    /// The library knows it (a tile in the grid), with or without files.
    public var known = false
    /// The names and kinds of the wanted lists that hold it.
    public var lists: [WantedSummary.ListInfo] = []
    /// For a collection: the wanted list its wallpapers were stored as (`collection-<id>`).
    public var collectionList: WantedSummary.ListInfo?
    public var title: String?

    public init() {}

    public var onBrowserList: Bool { lists.contains { $0.name == WorkshopBar.listName } }
}

/// The bar above an item page: what the file is, where it stands, and what can be done.
public struct WorkshopBar: Sendable, Equatable {
    /// The wanted list that «В список загрузки» adds to.
    public static let listName = "browser"

    public enum Subject: Sendable, Equatable {
        /// The Web API has not answered yet.
        case checking
        case known(WorkshopFacts)
        /// The Web API could not be asked (no network): the reason, in Russian.
        case unknown(String)
    }

    public var id: String
    public var subject: Subject
    public var presence: WorkshopPresence

    public init(id: String, subject: Subject, presence: WorkshopPresence) {
        self.id = id
        self.subject = subject
        self.presence = presence
    }

    public var facts: WorkshopFacts? {
        if case .known(let facts) = subject { return facts }
        return nil
    }

    public var isCollection: Bool { facts?.kind == .collection }

    /// The page may be a wallpaper: it is one, or it is not known what it is.
    private var mayBeWallpaper: Bool {
        switch subject {
        case .checking: return false
        case .unknown: return true
        case .known(let facts): return facts.kind == .wallpaper || facts.kind == .unavailable
        }
    }

    /// «В список загрузки» is offered for a wallpaper (the button exists).
    public var showsAdd: Bool { !isCollection }
    /// «Загрузить коллекцию» is offered for a collection, and while it is not known what the page is.
    public var showsCollection: Bool {
        if case .unknown = subject { return true }
        return isCollection
    }

    /// Why «В список загрузки» cannot be pressed; nil when it can.
    public var addDisabledReason: String? {
        switch subject {
        case .checking: return Text.workshopBarChecking
        case .known(let facts) where facts.kind == .otherApplication: return Text.workshopBarOtherApplication
        case .known(let facts) where facts.kind == .collection: return Text.workshopBarIsCollection
        default: break
        }
        if presence.downloaded { return Text.workshopAddAlreadyDownloaded }
        if presence.onBrowserList { return Text.workshopAddAlreadyListed }
        return nil
    }

    public var canAdd: Bool { showsAdd && addDisabledReason == nil }

    /// Increment 11: why «Подписаться» of the bar cannot be pressed; nil when it can.
    public var subscribeDisabledReason: String? {
        switch subject {
        case .checking: return Text.workshopBarChecking
        case .known(let facts) where facts.kind == .otherApplication: return Text.workshopBarOtherApplication
        case .known(let facts) where facts.kind == .collection: return Text.workshopBarIsCollection
        default: break
        }
        return presence.downloaded ? Text.workshopAddAlreadyDownloaded : nil
    }
    public var canSubscribe: Bool { showsAdd && subscribeDisabledReason == nil }
    /// The console line can be copied for anything that may be a wallpaper.
    public var canCopyCommand: Bool { mayBeWallpaper }
    public var canImportCollection: Bool { showsCollection }
    public var command: String { SteamCommands.item(id) }

    /// The line of the bar.
    public var status: String { Text.workshopBarStatus(self) }
}

/// The page the tab shows, as the model knows it: the address and the title (the only two things
/// the application reads of a page), what the address is, and the bar of an item page.
public struct WorkshopPage: Sendable, Equatable {
    public var address: String
    public var title: String
    public var kind: WorkshopAddress
    public var bar: WorkshopBar?

    public init(address: String, title: String, kind: WorkshopAddress, bar: WorkshopBar? = nil) {
        self.address = address
        self.title = title
        self.kind = kind
        self.bar = bar
    }
}
