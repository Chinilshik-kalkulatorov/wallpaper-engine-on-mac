import AgentCore
import AppKit
import Network
import WebKit

/// A web wallpaper: the second implementation of `WallpaperRenderer`. A `WKWebView` that shows the
/// item's entry page, served from the item folder under the item's own origin.
///
/// What the page gets and does not get is written down in the package README ("Web wallpapers").
/// In short: its own files, its own storage, the Wallpaper Engine property listener calls, and
/// nothing else. No native capability is bridged to it and no private WebKit switch is used.
/// Nothing is evaluated in the running page either: WebKit would run it as a user gesture, so
/// everything the agent asks of the page goes through `WebCourier`.
@MainActor
public final class WebRenderer: NSObject, WallpaperRenderer, WKNavigationDelegate, WKUIDelegate {
    public struct Configuration {
        /// Where the wallpaper keeps what it stores (localStorage, IndexedDB, caches).
        public enum Storage: Equatable, Sendable {
            /// The item's own store, kept between runs.
            case persistent
            /// A fresh store that is gone with the web view. For tests.
            case ephemeral
        }

        /// The parts of the network block, so that tests can prove each of them alone. The agent
        /// always uses all of them.
        public struct Defences: OptionSet, Sendable {
            public let rawValue: Int
            public init(rawValue: Int) { self.rawValue = rawValue }
            /// The compiled content rule list.
            public static let contentRules = Defences(rawValue: 1)
            /// The Content-Security-Policy header.
            public static let securityPolicy = Defences(rawValue: 2)
            /// Refusing http(s) navigations of frames in the navigation delegate. (Navigations of
            /// the page itself are always refused, also with the network allowed.)
            public static let navigationPolicy = Defences(rawValue: 4)
            /// Taking `RTCPeerConnection` away from the page.
            public static let noPeerConnections = Defences(rawValue: 8)
            /// A proxy configuration for the wallpaper's data store that leads to a listener of the
            /// agent, which refuses everything.
            public static let deadEndProxy = Defences(rawValue: 16)
            public static let all: Defences = [.contentRules, .securityPolicy, .navigationPolicy, .noPeerConnections, .deadEndProxy]
        }

        /// The item folder: where files are served from.
        public var folder: URL
        /// Increment 11 (capability `preset-files`): the folder of a preset, whose `files/` are
        /// served behind the item folder for requests under `files/` it does not have. Nil: none.
        public var presetRoot: URL?
        /// Round 2 of 1.0.0: the `directory` properties whose value names a folder of the preset,
        /// by property name, as addresses (`PropertySet.directoryAddresses`). The page is handed
        /// the files of each once it has its properties.
        public var directories: [String: PresetDirectory] = [:]
        /// Round 3 of 1.0.0 (capability `web-user-files`): the files and folders of this Mac the
        /// owner chose for the page's `file` and `directory` properties, served read-only under
        /// `~user/` and nothing else of the disk (`WebUserFiles`).
        public var userFiles = WebUserFiles()
        /// Round 3 (capability `reset-web-storage`): the page's own web storage (local storage,
        /// IndexedDB, caches, cookies of its origin) is emptied before the page is loaded.
        public var clearStorage = false
        /// The entry page, a file inside `folder`.
        public var entry: URL
        public var identity: WebItemIdentity
        public var allowNetwork = false
        /// Muted: media that carries sound needs a click to start, and a wallpaper never gets one.
        public var muted = true
        /// Review of round 2 of 1.0.0: silenced apart from `muted` (a rule with the action
        /// `mute`, the rule `audioOutput`, the second copy of a layout): the page is loaded
        /// with the volume factor 0 and takes the option `volume` when the silence ends
        /// (`setSilenced`), without being loaded again.
        public var silenced = false
        /// Announced to the page through `applyGeneralProperties`.
        public var frameRate = 30
        /// Size of the presentation in points.
        public var size = CGSize(width: 1280, height: 800)
        public var storage = Storage.persistent
        /// Where the compiled rule list is kept.
        public var rulesDirectory: URL
        /// Where persistent stores are recorded; nil for none.
        public var storeIndex: URL?
        public var properties = PropertyPayload.empty
        /// The playback options in force when the wallpaper is set. Nil: the defaults, with
        /// `frameRate` as the frame-rate limit.
        public var options: PlaybackOptions?
        public var defences = Defences.all
        /// The page has this long to finish loading.
        public var loadTimeout: TimeInterval = TimeLimits.webLoad
        /// A health check waits this long for the page to answer.
        public var healthLimit: TimeInterval = 5
        public var log: (@Sendable (String) -> Void)?

        public init(folder: URL, entry: URL, identity: WebItemIdentity, rulesDirectory: URL) {
            self.folder = folder
            self.entry = entry
            self.identity = identity
            self.rulesDirectory = rulesDirectory
        }
    }

    public let kind = "web"
    private let configuration: Configuration
    /// The playback options in force.
    private var options: PlaybackOptions
    /// The colour settings as Core Image filters for the view that holds the page (increment
    /// 6); empty while they change nothing.
    private var colourFilters: [CIFilter] = []
    private var colourFiltersHandler: (@MainActor () -> Void)?
    private let container: WebContainerView
    private let webView: WKWebView
    private let handler: ItemSchemeHandler
    /// The dead end of the proxy configuration; nil while the network is allowed.
    private let sink: NetworkSink?
    private let sinkFailure: String?
    /// How the running page is reached without a user gesture.
    private let courier: WebCourier
    private let entryURL: URL?
    private let entryPath: String

    private var tornDown = false
    private var loaded = false
    private var loadedAt: Date?
    private var paused = true
    /// Raised by every pause and resume, so that a picture taken for an older pause is dropped.
    private var pauseSerial = 0
    private var properties: PropertyPayload
    private var propertiesDelivered = false
    private var userPropertyCalls = 0
    private var deliveryTask: Task<Void, Never>?
    private var loadWaiter: CheckedContinuation<String?, Never>?
    private var loadOutcome: String??
    private var committed = false
    private var initialNavigation: WKNavigation?
    private var terminated: String?
    private var missedHealthChecks = 0
    private var notes: [String] = []
    private var refusedHosts: [String: Int] = [:]
    private var refusedTotal = 0
    private var pointerEvents = 0
    private var lastPointer: CGPoint?
    /// True between a press that went to the page and its release.
    private var buttonDown = false
    /// Clicks the page really got: counted when the page answers that it dispatched `click`.
    private var clickEvents = 0
    /// Increment 6: the page registered an audio listener (the courier was told so).
    private var audioListenerSeen = false
    private var audioDeliveries = 0
    /// Silenced apart from the sound switch: what was asked for last (`setSilenced`, or the
    /// configuration), and what the page has. The page's volume factor is 0 meanwhile.
    private var silenceWanted: Bool
    private var silenced: Bool
    private var audioChangeHandler: (@MainActor () -> Void)?
    private var cached: WebStatus

    /// The web content processes of this user that existed before the web view was made.
    private let processesBefore: Set<WebKitProcesses.Identity>
    /// The web content process that appeared for this page (see `WebContentClaims`).
    private var contentProcess: WebKitProcesses.Identity?
    /// True once two health checks in a row went unanswered.
    private var hung = false
    /// When the session's current hold began, and the CPU time of the page's process then.
    private var heldSince: Date?
    private var heldCPUStart: Double?
    /// The `keepPicture` of the current hold.
    private var keepsPicture = false
    /// Questions waiting for the page's answer, so that teardown can end them.
    private var pendingEvaluations: [Int: CheckedContinuation<Evaluation, Never>] = [:]
    /// The courier's number of each such question, to withdraw it at its time limit.
    private var pendingCommands: [Int: Int] = [:]
    private var evaluationCounter = 0

    /// How long the page is asked for its listener after the load before the agent gives up.
    static let listenerWait: TimeInterval = 10

    public init(configuration: Configuration) {
        self.configuration = configuration
        properties = configuration.properties
        let options = configuration.options ?? OptionChanges().resolved(defaultFPS: configuration.frameRate)
        self.options = options
        colourFilters = ColourPass.filters(for: options, table: nil)
        let identity = configuration.identity
        let frame = NSRect(origin: .zero, size: configuration.size)

        let relative = WebItemIdentity.relativeComponents(of: configuration.entry, in: configuration.folder)
        entryURL = relative.flatMap { identity.url(forRelativePath: $0) }
        entryPath = relative?.joined(separator: "/") ?? configuration.entry.lastPathComponent

        let blocksNetwork = !configuration.allowNetwork
        let policy = blocksNetwork && configuration.defences.contains(.securityPolicy) ? WebNetworkBlock.contentSecurityPolicy : nil
        handler = ItemSchemeHandler(root: configuration.folder, identity: identity, securityPolicy: policy,
                                    preset: configuration.presetRoot.map { WebPresetFiles(presetRoot: $0) },
                                    userFiles: configuration.userFiles.isEmpty ? nil : configuration.userFiles)

        let web = WKWebViewConfiguration()
        switch configuration.storage {
        case .persistent:
            web.websiteDataStore = WKWebsiteDataStore(forIdentifier: identity.storeIdentifier)
        case .ephemeral:
            web.websiteDataStore = .nonPersistent()
        }
        // The store object of an item may still carry the setting of an earlier renderer, so it is
        // set either way.
        if blocksNetwork, configuration.defences.contains(.deadEndProxy) {
            do {
                let listener = try NetworkSink()
                sink = listener
                sinkFailure = nil
                let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: listener.port) ?? .any)
                web.websiteDataStore.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: endpoint)]
            } catch {
                sink = nil
                sinkFailure = "\(error)"
            }
        } else {
            sink = nil
            sinkFailure = nil
            web.websiteDataStore.proxyConfigurations = []
        }
        web.setURLSchemeHandler(handler, forURLScheme: WebItemIdentity.scheme)
        web.preferences.javaScriptCanOpenWindowsAutomatically = false
        // The check of visited addresses against a list of fraudulent sites is traffic the page did
        // not ask for; a wallpaper navigates nowhere.
        web.preferences.isFraudulentWebsiteWarningEnabled = false
        web.preferences.isElementFullscreenEnabled = false
        web.mediaTypesRequiringUserActionForPlayback = configuration.muted ? .audio : []
        web.allowsAirPlayForMediaPlayback = false
        web.suppressesIncrementalRendering = false
        let scripts = web.userContentController
        scripts.addUserScript(WKUserScript(source: WebScripts.wallpaperAPI, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.addUserScript(WKUserScript(source: WebScripts.refusals, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // Round 2 of 1.0.0: `'file:///' + <a preset's file>` becomes an address of the item scheme.
        scripts.addUserScript(WKUserScript(source: WebScripts.presetAddresses, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        silenceWanted = configuration.silenced
        silenced = configuration.silenced
        scripts.addUserScript(WKUserScript(source: WebScripts.playback(volume: configuration.silenced ? 0 : options.volume, frameLimit: options.fps),
                                           injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if blocksNetwork, configuration.defences.contains(.noPeerConnections) {
            scripts.addUserScript(WKUserScript(source: WebScripts.noPeerConnections, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        scripts.addUserScript(WKUserScript(source: WebScripts.blockedRequestMonitor(itemHost: identity.host), injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false, in: WKContentWorld.world(name: WebScripts.monitorWorldName)))
        // The way to the running page (`WebCourier`): a message handler in the monitor world
        // only, the script there that asks it for work, and its counterpart in the page's world.
        let courier = WebCourier(world: WKContentWorld.world(name: WebScripts.monitorWorldName))
        self.courier = courier
        let token = WebScripts.courierToken()
        scripts.addScriptMessageHandler(courier, contentWorld: WKContentWorld.world(name: WebScripts.monitorWorldName), name: WebCourier.handlerName)
        scripts.addUserScript(WKUserScript(source: WebScripts.pageOperations(token: token), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.addUserScript(WKUserScript(source: WebScripts.courier(token: token), injectionTime: .atDocumentStart,
                                           forMainFrameOnly: true, in: WKContentWorld.world(name: WebScripts.monitorWorldName)))

        // Before the web view exists, so that the process WebKit starts for it is not among them.
        processesBefore = WebKitProcesses.allWebContent()
        webView = WKWebView(frame: frame, configuration: web)
        webView.autoresizingMask = [.width, .height]
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.allowsLinkPreview = false
        webView.underPageBackgroundColor = .black

        container = WebContainerView(frame: frame)
        container.wantsLayer = true
        container.mirrored = options.flip
        container.layer?.backgroundColor = CGColor(gray: 0, alpha: 1)
        container.layer?.contentsGravity = .resize
        container.autoresizingMask = [.width, .height]
        container.addSubview(webView)

        cached = WebStatus(origin: identity.origin, entry: entryPath, itemKey: identity.itemKey,
                           dataStore: configuration.storage == .persistent ? identity.storeIdentifier.uuidString : nil,
                           announcedFrameRate: options.fps,
                           network: WebStatus.Network(allowed: configuration.allowNetwork))
        cached.frameLimit = options.fps
        cached.volume = configuration.silenced ? 0 : options.volume
        cached.silenced = configuration.silenced ? true : nil
        cached.flipped = options.flip
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // A question that changes nothing and is no script: it only makes WebKit wake the page's
        // process when that is suspended (`WebCourier.wake`).
        courier.wake = { [weak webView] in webView?.requestMediaPlaybackState { _ in } }
        courier.onEvent = { [weak self] name in
            guard let self, !self.tornDown, name == "audio-listener", !self.audioListenerSeen else { return }
            self.audioListenerSeen = true
            self.log("the page registered an audio listener: it reads sound")
            self.audioChangeHandler?()
        }
    }

    public var presentation: RendererPresentation { .view(container) }

    private func log(_ message: String) {
        configuration.log?("web \(configuration.identity.itemKey): \(message)")
    }

    // MARK: Load

    public func prepare() async throws -> RendererLoadResult {
        guard let entryURL else {
            throw RendererError("the entry page is not inside the item folder")
        }
        // The scheme handler would answer "not found" with a page of its own, which loads fine.
        guard FileManager.default.fileExists(atPath: configuration.entry.path) else {
            throw RendererError("the entry page does not exist: \(configuration.entry.path)")
        }
        if configuration.storage == .persistent, let index = configuration.storeIndex {
            do {
                try WebDataStores.record(configuration.identity, index: index)
            } catch {
                throw RendererError("the wallpaper's web storage could not be recorded in \(index.path): \(error.localizedDescription)")
            }
        }
        // Round 3 of 1.0.0: «Сбросить» empties the page's own storage before it is loaded again.
        if configuration.clearStorage {
            let store = webView.configuration.websiteDataStore
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            guard !tornDown else { throw RendererError("replaced by a newer request") }
            notes.append("the page's web storage was emptied before it was loaded")
            log("its web storage was emptied before the load")
        }
        // Without each part of the block the page is not loaded at all: it must not fail open.
        if let sinkFailure {
            throw RendererError("the network block could not be installed: no dead-end proxy (\(sinkFailure))")
        }
        if !configuration.allowNetwork, configuration.defences.contains(.contentRules) {
            let list = try await Self.networkRuleList(in: configuration.rulesDirectory)
            guard !tornDown else { throw RendererError("replaced by a newer request") }
            webView.configuration.userContentController.add(list)
        }

        let started = Date()
        let timeout = configuration.loadTimeout
        // One renderer at a time from the load until its process is known (`WebContentClaims`).
        await WebContentClaims.enter()
        guard !tornDown else {
            WebContentClaims.leave()
            throw RendererError("replaced by a newer request")
        }
        let entered = Int64(Date().timeIntervalSince1970 * 1_000_000)
        initialNavigation = webView.load(URLRequest(url: entryURL))
        await findContentProcess(enteredAt: entered)
        WebContentClaims.leave()
        let remaining = max(1, timeout - Date().timeIntervalSince(started))
        let outcome: String?? = await Deadline.run(seconds: remaining) { @MainActor [weak self] () -> String? in
            guard let self else { return "the wallpaper was replaced" }
            return await self.waitForLoad()
        }
        guard !tornDown else { throw RendererError("replaced by a newer request") }
        switch outcome {
        case .some(.none):
            break
        case .some(.some(let reason)):
            throw RendererError("the page could not be loaded: \(reason)")
        case .none:
            // Nothing arrived at all: a failure. Something is showing: the page is slow, which a
            // page that waits for the network may be for good.
            guard committed else {
                throw RendererError("the page did not start loading within \(Int(timeout)) s")
            }
            notes.append("the page had not finished loading after \(Int(timeout)) s")
            finishLoad(nil)
        }
        loaded = true
        loadedAt = Date()
        cached.loaded = true
        startDelivery()
        return RendererLoadResult(notes: notes)
    }

    /// Finds the web content process that appeared for this page: one of ours (by its Launch
    /// Services name) that did not exist before the web view was made and that no other live
    /// renderer has claimed. When more than one fits, only those started after this renderer
    /// entered `WebContentClaims` count. Waits for the first commit (at most 5 s) and then up to
    /// 2 s for the process to carry its name. No answer leaves the process unknown.
    private func findContentProcess(enteredAt entered: Int64) async {
        let commitDeadline = Date().addingTimeInterval(5)
        while !tornDown, !committed, loadOutcome == nil, Date() < commitDeadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let me = ObjectIdentifier(self)
        let findDeadline = Date().addingTimeInterval(2)
        var found: WebKitProcesses.Identity?
        var lastCount = 0
        while !tornDown {
            var candidates = WebKitProcesses.ownWebContent().subtracting(processesBefore)
                .filter { !WebContentClaims.isClaimed($0, byOtherThan: me) }
            if candidates.count > 1 { candidates = candidates.filter { $0.started >= entered } }
            lastCount = candidates.count
            if candidates.count == 1 {
                found = candidates.first
                break
            }
            if Date() >= findDeadline { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !tornDown else { return }
        contentProcess = found
        cached.contentProcess = found?.pid
        WebContentClaims.claim(me, found)
        if found == nil {
            log("its web content process could not be told apart (\(lastCount) candidates); it cannot be ended if the page hangs")
        }
    }

    /// Resolves with nil when the page has loaded, or with the reason it did not.
    private func waitForLoad() async -> String? {
        if let loadOutcome { return loadOutcome }
        return await withCheckedContinuation { continuation in
            loadWaiter = continuation
        }
    }

    private func finishLoad(_ failure: String?) {
        guard loadOutcome == nil else { return }
        loadOutcome = .some(failure)
        loadWaiter?.resume(returning: failure)
        loadWaiter = nil
    }

    private static func networkRuleList(in directory: URL) async throws -> WKContentRuleList {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw RendererError("the network block could not be installed: cannot create \(directory.path): \(error.localizedDescription)")
        }
        guard let store = WKContentRuleListStore(url: directory) else {
            throw RendererError("the network block could not be installed: no rule list store at \(directory.path)")
        }
        let identifier = WebNetworkBlock.ruleListIdentifier
        if let existing = try? await store.contentRuleList(forIdentifier: identifier) {
            return existing
        }
        do {
            guard let compiled = try await store.compileContentRuleList(forIdentifier: identifier,
                                                                         encodedContentRuleList: WebNetworkBlock.ruleListJSON) else {
                throw RendererError("the network block could not be installed: WebKit compiled no rule list")
            }
            return compiled
        } catch let error as RendererError {
            throw error
        } catch {
            throw RendererError("the network block could not be installed: \(error.localizedDescription)")
        }
    }

    // MARK: Wallpaper Engine API

    private var generalProperties: String { "{\"fps\":\(options.fps)}" }

    // MARK: Playback options

    /// What a page can be held to with public means: the loudness of its own sound sources and
    /// the pace of its animation frames (`WebScripts.playback`), and a mirror of the view. A page
    /// has no rate, and no size of its own that could be fitted, stretched or centred: it is laid
    /// out for the display, so `rate`, `scaling` and `background` change nothing.
    ///
    /// The colour settings (increment 6) are Core Image filters on the view that holds the page.
    /// Wallpaper Engine offers no image filter for a web page, and a page has no parallax.
    public var optionSupport: OptionSupport {
        var support = OptionSupport(volume: .live, rate: .none, scaling: .none, background: .none, flip: .live, fps: .live)
        support.setColour(.live)
        // Round 2 of 1.0.0: a page lays itself out (`position`, `panX`, `panY`, `zoom`: none);
        // `audio` decides at once whether its audio listeners get the sound.
        support.audio = .live
        return support
    }

    public var contentFilters: [CIFilter] { colourFilters }

    public func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void) {
        colourFiltersHandler = handler
    }

    public func setOptions(_ new: PlaybackOptions, changed: [String]) async throws -> OptionOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        let old = options
        options = new
        if changed.contains(where: { ["color", "brightness", "contrast", "saturation", "hue"].contains($0) }) {
            colourFilters = ColourPass.filters(for: new, table: nil)
            colourFiltersHandler?()
        }
        if new.flip != old.flip {
            container.mirrored = new.flip
            cached.flipped = new.flip
            // A picture that stands in for the page while it is paused is mirrored with it.
            if let picture = container.layer?.contents, CFGetTypeID(picture as CFTypeRef) == CGImage.typeID,
               let mirrored = Self.mirrored(picture as! CGImage) {
                setPicture(mirrored, alreadyMirrored: true)
            }
        }
        guard loaded else { return OptionOutcome() }
        // (While the page is silenced its factor stays 0; the option is taken when the silence ends.)
        if new.volume != old.volume, !silenceWanted {
            guard await pushVolume() else {
                options.volume = old.volume
                throw RendererError("the page did not take the volume: it did not answer")
            }
        }
        if new.fps != old.fps {
            guard case .value(let answer) = await ask(.setPlaybackFrameLimit(new.fps), limit: 5), answer != "absent" else {
                options.fps = old.fps
                throw RendererError("the page did not take the frame-rate limit: it did not answer")
            }
            cached.frameLimit = new.fps
            cached.announcedFrameRate = new.fps
            // The page is told too, as Wallpaper Engine tells it (`applyGeneralProperties`).
            if propertiesDelivered { _ = await deliver(user: nil, general: generalProperties) }
        }
        return OptionOutcome()
    }

    /// The same picture, left and right exchanged.
    private static func mirrored(_ image: CGImage) -> CGImage? {
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(image.width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// Hands the complete set of properties to the page: once, as soon as the page has a
    /// `wallpaperPropertyListener`. Wallpaper Engine's documentation tells authors to create the
    /// listener at the top level of a script, so it normally exists when the page has loaded; a
    /// page that creates it a little later is still served for `listenerWait` seconds.
    private func startDelivery() {
        deliveryTask?.cancel()
        deliveryTask = Task { @MainActor [weak self] in
            let deadline = Date().addingTimeInterval(Self.listenerWait)
            while !Task.isCancelled {
                guard let self, !self.tornDown else { return }
                if await self.deliverAll() {
                    await self.deliverDirectories()
                    return
                }
                if Date() > deadline {
                    self.log("the page defined no wallpaperPropertyListener within \(Int(Self.listenerWait)) s; its properties were not handed over")
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private struct Delivery: Decodable {
        var listener: Bool
        var user: Bool
        var general: Bool
        var error: String?
    }

    /// True when the page has a listener and was given everything it has a callback for.
    private func deliverAll() async -> Bool {
        let sent = properties
        guard let delivery = await deliver(user: sent.json, general: generalProperties), delivery.listener else { return false }
        propertiesDelivered = true
        // A change that arrived while the script ran is handed over as well.
        if sent != properties { _ = await deliver(user: properties.json, general: nil) }
        return true
    }

    private func deliver(user: String?, general: String?) async -> Delivery? {
        guard case .value(let text) = await ask(.deliver(user: user, general: general), limit: 5),
              let delivery = try? JSONDecoder().decode(Delivery.self, from: Data(text.utf8)) else { return nil }
        if delivery.user { userPropertyCalls += 1 }
        if let error = delivery.error { log("the page's property listener threw: \(error)") }
        return delivery
    }

    public func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws {
        guard !tornDown, loaded else { throw RendererError("the page is not loaded") }
        let previous = properties
        properties = all
        guard !changed.isEmpty else { return }
        // Before the first delivery the complete set is still on its way and will carry the change.
        guard propertiesDelivered else {
            if deliveryTask != nil, await deliverAll() { return }
            properties = previous
            throw RendererError("the page has no wallpaperPropertyListener, so it cannot be told about the change")
        }
        guard let delivery = await deliver(user: changed.json, general: nil) else {
            properties = previous
            throw RendererError("the page did not answer, so it could not be told about the change")
        }
        guard delivery.user else {
            properties = previous
            throw RendererError("the page has no wallpaperPropertyListener.applyUserProperties, so it cannot be told about the change")
        }
    }

    /// Whether media with sound may start by itself is a setting of the web view's configuration
    /// (`mediaTypesRequiringUserActionForPlayback`), fixed when the view is made, and WebKit has
    /// no public call that mutes a running page. So the page cannot be switched while it runs:
    /// the session makes the renderer again and the page loads from its beginning.
    public func setMuted(_ muted: Bool) async throws -> MuteOutcome {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        guard muted != configuration.muted else { return .live }
        return .needsRebuild("the sound was switched \(muted ? "off" : "on") by loading the page again: WebKit has no public "
            + "call that changes the sound of a running page")
    }

    /// Review of round 2 of 1.0.0: a page is silenced apart from its sound switch, while it
    /// goes on as it is. Its volume factor (the one the option `volume` sets: every media
    /// element and every Web Audio destination of the page and of its frames goes through it,
    /// `WebScripts.playback`) is driven to 0 and back to the option's value; nothing is loaded
    /// again, and the sound switch (`setMuted`) stays what the owner chose.
    public var silencesApart: Bool { true }

    public func setSilenced(_ value: Bool) async throws {
        guard !tornDown else { throw RendererError("the wallpaper is gone") }
        guard value != silenceWanted || value != silenced else { return }
        guard loaded else { throw RendererError("the page is not loaded yet") }
        let before = silenceWanted
        silenceWanted = value
        guard await pushVolume() else {
            if silenceWanted == value { silenceWanted = before }
            throw RendererError("the page did not take the \(value ? "silence" : "end of the silence"): it did not answer")
        }
        log("the page \(value ? "is silenced: its volume factor is 0" : "sounds again: its volume factor is \(options.volume)") (it was not loaded again)")
    }

    /// Sends the page the volume factor that holds now: 0 while it is silenced, else the option
    /// `volume`. Looks again when either changed while the page was being told, so that the
    /// last word wins whatever the order of the answers. False when the page did not take it.
    private func pushVolume() async -> Bool {
        while true {
            let silence = silenceWanted
            let factor = silence ? 0 : options.volume
            guard case .value(let answer) = await ask(.setPlaybackVolume(factor), limit: 5), answer != "absent" else { return false }
            silenced = silence
            cached.volume = factor
            cached.silenced = silence ? true : nil
            if silence == silenceWanted, factor == (silenceWanted ? 0 : options.volume) { return true }
        }
    }

    // MARK: Pause policy

    public var isAdvancing: Bool {
        !tornDown && loaded && !paused && failure == nil
    }

    public var position: Double {
        loadedAt.map { Date().timeIntervalSince($0) } ?? 0
    }

    public var loopCount: Int { 0 }

    /// WebKit stops `requestAnimationFrame` and slows timers to one per second for a view that is
    /// not visible (measured, see NOTES.md). The agent therefore hides the web view, so that the
    /// same happens for a pause the window server knows nothing about (a `pause` request while the
    /// desktop is showing), and puts a picture of the page in its place. Media is suspended, and
    /// the page is told through `setPaused`.
    ///
    /// The picture is taken only when `keepPicture` is true (the owner paused the wallpaper and can
    /// see it). In every other hold nobody can see the window, so there is no picture and the
    /// bitmap it would cost is not kept. Called again during a hold with a different
    /// `keepPicture`, the picture is dropped, or taken then: the web view is shown for the moment
    /// the snapshot takes (the page stays told it is paused and its media stays suspended).
    public func pause(keepPicture: Bool) {
        guard !tornDown else { return }
        let alreadyHeld = heldSince != nil
        if alreadyHeld && keepPicture == keepsPicture { return }
        paused = true
        cached.paused = true
        keepsPicture = keepPicture
        pauseSerial += 1
        let serial = pauseSerial
        if !alreadyHeld {
            heldSince = Date()
            heldCPUStart = contentProcess.flatMap { WebKitProcesses.cpuSeconds(of: $0) }
            courier.send(.setPaused(true))
            webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        }
        guard keepPicture, loaded else {
            webView.isHidden = true
            setPicture(nil)
            return
        }
        webView.isHidden = false
        // The completion handler holds no reference to the view: a page that hangs never answers,
        // and must not keep its web view alive.
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            guard let self, !self.tornDown, self.pauseSerial == serial else { return }
            if let image, let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                self.setPicture(picture)
            }
            self.webView.isHidden = true
        }
        // A page that never delivers its picture is hidden all the same.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.tornDown, self.pauseSerial == serial else { return }
                self.webView.isHidden = true
            }
        }
    }

    /// The picture is the container's own content, which the mirror of the web view (a
    /// transform of the container's sublayers) does not reach: it is mirrored in its pixels.
    private func setPicture(_ picture: CGImage?, alreadyMirrored: Bool = false) {
        var shown = picture
        if let picture, options.flip, !alreadyMirrored { shown = Self.mirrored(picture) ?? picture }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.layer?.contents = shown
        CATransaction.commit()
    }

    /// True while a picture of the page is shown in place of the hidden web view. For the tests.
    var showsPicture: Bool { container.layer?.contents != nil }

    public func resume() {
        guard !tornDown else { return }
        paused = false
        cached.paused = false
        heldSince = nil
        heldCPUStart = nil
        keepsPicture = false
        pauseSerial += 1
        let serial = pauseSerial
        webView.isHidden = false
        webView.setAllMediaPlaybackSuspended(false, completionHandler: nil)
        courier.send(.setPaused(false))
        // The picture goes when the live view has had time to paint over it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pauseSerial == serial else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.container.layer?.contents = nil
                CATransaction.commit()
            }
        }
    }

    // MARK: Pointer

    public var wantsPointer: Bool { true }

    public func pointerMoved(to point: CGPoint) {
        // A mirrored page has the cursor on its other side.
        let point = options.flip ? CGPoint(x: container.bounds.width - point.x, y: point.y) : point
        guard !tornDown, loaded, !paused, terminated == nil, point != lastPointer else { return }
        lastPointer = point
        pointerEvents += 1
        courier.send(.pointerMove(x: point.x, y: point.y))
    }

    /// A web page takes clicks: whatever its script listens for.
    public var takesClicks: Bool { true }

    /// The left mouse button as `mousedown`, `mouseup` and `click` at the element under the
    /// pointer (`WebScripts.Operation.pointerButton`), at the place the pointer position is
    /// forwarded to (mirrored with the page). A press reaches only a page that is loaded, plays
    /// and whose process lives; its release or cancellation always follows, also when the page
    /// has been held meanwhile, but not when its process has ended (false: nobody is there).
    ///
    /// True means the event was sent to the page. A click is counted later, when the page
    /// answers that it dispatched `click`: not for a release the page never got, and not when
    /// the page removed the element that was pressed (a browser gives no `click` then either).
    public func pointerButton(_ phase: PointerButtonPhase, at point: CGPoint) -> Bool {
        let point = options.flip ? CGPoint(x: container.bounds.width - point.x, y: point.y) : point
        guard !tornDown, loaded else { return false }
        switch phase {
        case .down:
            guard !paused, !buttonDown, terminated == nil else { return false }
            buttonDown = true
            // The press is where the pointer is: the next position is a movement from here.
            lastPointer = point
        case .up, .cancel:
            guard buttonDown else { return false }
            buttonDown = false
            // The page that took the press is gone with its process.
            guard terminated == nil else { return false }
        }
        courier.send(.pointerButton(phase, x: point.x, y: point.y)) { [weak self] outcome in
            guard let self, !self.tornDown else { return }
            switch outcome {
            case .value(let answer):
                guard phase == .up else { return }
                if answer.hasSuffix(" click") {
                    self.clickEvents += 1
                } else {
                    self.log("the release gave no click: the element that was pressed is no longer in the page")
                }
            case .failed(let reason):
                self.log("the mouse button (\(phase.rawValue)) did not reach the page: \(reason)")
            case .dropped:
                self.log("the mouse button (\(phase.rawValue)) did not reach the page: it does not take anything at the moment")
            }
        }
        return true
    }

    // MARK: Audio response

    /// True once the page registered an audio listener, while the page lives.
    public var readsAudio: Bool {
        audioListenerSeen && !tornDown && terminated == nil
    }

    /// The listeners get the values through the courier (an operation of the page's world
    /// handed over as the reply to the page's own request for work): no user gesture, nothing
    /// evaluated. Only while the page plays; a value that is still waiting is replaced by the
    /// newer one, so a page slower than 30 a second gets the newest.
    public func deliverAudio(_ values: [Float]) {
        guard readsAudio, loaded, !paused, values.count == 128 else { return }
        audioDeliveries += 1
        courier.send(.audio(values))
    }

    public func setAudioChangeHandler(_ handler: @escaping @MainActor () -> Void) {
        audioChangeHandler = handler
    }

    // MARK: Status and health

    public var failure: String? { terminated }

    public var status: RendererStatus {
        var web = cached
        web.loaded = loaded
        web.paused = paused
        web.pointerEvents = pointerEvents
        web.clickEvents = clickEvents
        if let caught = sink?.counts {
            web.network.strayConnections = caught.total
            web.network.strayHosts = Self.sorted(caught.hosts)
        }
        // Refused by the delegate, plus stopped by the guard in the page before they started.
        web.network.refusedNavigations = refusedTotal + guardedNavigations.total
        web.network.refusedHosts = Self.sorted(refusedHosts.merging(guardedNavigations.hosts, uniquingKeysWith: +))
        web.api.propertiesDelivered = propertiesDelivered
        web.api.userPropertyCalls = userPropertyCalls
        var files = handler.counts
        // Absent while 0, so that the block of a wallpaper without a preset stays as it was.
        files.rewrittenAddresses = presetCounts.rewritten > 0 ? presetCounts.rewritten : nil
        files.directoryFiles = presetCounts.directoryFiles > 0 ? presetCounts.directoryFiles : nil
        files.randomFileAnswers = presetCounts.randomAnswers > 0 ? presetCounts.randomAnswers : nil
        web.files = files
        if audioListenerSeen {
            web.api.audioListeners = web.api.audioListeners ?? 1
            web.api.audioDeliveries = audioDeliveries
        }
        let health = terminated != nil ? "failed" : (missedHealthChecks > 0 ? "unresponsive" : "ok")
        return RendererStatus(kind: kind, health: health, failure: terminated, notes: notes, processes: processes,
                              held: heldUsage, web: web)
    }

    /// The current hold and what the page's own process used during it. The CPU figure is read
    /// now (one `proc_pid_rusage` call); it is nil when the process is not known.
    private var heldUsage: HeldUsage? {
        guard !tornDown, loaded, paused, let heldSince else { return nil }
        var cpu: Double?
        if let contentProcess, let start = heldCPUStart, let now = WebKitProcesses.cpuSeconds(of: contentProcess) {
            cpu = max(0, now - start)
        }
        return HeldUsage(seconds: Date().timeIntervalSince(heldSince), cpuSeconds: cpu, keepsPicture: keepsPicture)
    }

    private var processes: [RendererProcess] = []

    private struct PageReport: Decodable {
        var visibility: String
        var applyUserProperties: Bool
        var applyGeneralProperties: Bool
        var setPaused: Bool
        var calls: [String: Int]
        var rewritten: Int?
        var randomAnswers: Int?
    }

    /// Round 2 of 1.0.0: `file:` addresses the page built that the page script turned into the
    /// item scheme, files handed to the page for folder properties, and random-file requests
    /// answered, as of the last refresh.
    private var presetCounts: (rewritten: Int, directoryFiles: Int, randomAnswers: Int) = (0, 0, 0)

    /// Hands the page the files of each folder property of the preset (`Configuration
    /// .directories`): kept for `wallpaperRequestRandomFileForProperty`, and given to
    /// `userDirectoryFilesAddedOrChanged` when the page defines it.
    private func deliverDirectories() async {
        let preset = configuration.presetRoot.map { WebPresetFiles(presetRoot: $0) }
        for name in configuration.directories.keys.sorted() {
            guard let directory = configuration.directories[name] else { continue }
            // Round 3 of 1.0.0: a folder the owner chose, or one of the preset.
            let files: [String]
            if let folder = directory.userFolder {
                files = configuration.userFiles.directoryListing(folder: folder)
            } else if let preset {
                files = preset.directoryListing(address: directory.address)
            } else {
                continue
            }
            guard !tornDown else { return }
            let whose = directory.userFolder == nil ? "of the preset" : "(a folder chosen for it)"
            if case .value(let answer) = await ask(.directory(property: name, files: files, call: directory.fetchAll), limit: 5) {
                presetCounts.directoryFiles += files.count
                log("the folder property \(name) \(whose): \(files.count) file(s) handed to the page (\(answer))")
            } else {
                log("the folder property \(name) \(whose): the page did not answer; \(files.count) file(s) not handed over")
            }
        }
    }

    private struct AudioReport: Decodable {
        var listeners: Int
        var deliveries: Int
    }

    private struct PlaybackReport: Decodable {
        var volume: Double?
        var elements: Int?
        var contexts: Int?
        var frameLimit: Int?
        var frames: Int?
    }

    private struct BlockedReport: Decodable {
        var total: Int
        var hosts: [String: Int]
        var guarded: Bool
        var navigations: Int
        var navigationHosts: [String: Int]
    }

    /// Navigations the page-side guard stopped before they started, as of the last refresh.
    private var guardedNavigations: (total: Int, hosts: [String: Int]) = (0, [:])

    public func refreshStatus(limit: TimeInterval) async {
        guard !tornDown else { return }
        processes = WebKitProcesses.current()
        guard loaded else { return }
        // Three questions to the page share the limit.
        let half = max(0.05, limit / 3)
        if case .value(let text) = await ask(.readPage, limit: half),
           let report = try? JSONDecoder().decode(PageReport.self, from: Data(text.utf8)) {
            cached.visibility = report.visibility
            cached.api.applyUserProperties = report.applyUserProperties
            cached.api.applyGeneralProperties = report.applyGeneralProperties
            cached.api.setPaused = report.setPaused
            presetCounts.rewritten = report.rewritten ?? presetCounts.rewritten
            presetCounts.randomAnswers = report.randomAnswers ?? presetCounts.randomAnswers
            // The audio listener is served since increment 6.
            cached.api.requestedUnsupported = report.calls.filter { $0.value > 0 && $0.key != "wallpaperRegisterAudioListener" }.keys.sorted()
            if report.calls["wallpaperRegisterAudioListener", default: 0] > 0, !audioListenerSeen {
                // The courier's word was lost (the page's process was busy): the count says it too.
                audioListenerSeen = true
                audioChangeHandler?()
            }
        }
        if audioListenerSeen, case .value(let text) = await ask(.readAudio, limit: half),
           let report = try? JSONDecoder().decode(AudioReport.self, from: Data(text.utf8)) {
            cached.api.audioListeners = report.listeners
        }
        if case .value(let text) = await ask(.readPlayback, limit: half),
           let report = try? JSONDecoder().decode(PlaybackReport.self, from: Data(text.utf8)), report.frameLimit != nil {
            cached.volume = report.volume
            cached.mediaElements = report.elements
            cached.audioContexts = report.contexts
            cached.frameLimit = report.frameLimit
            cached.animationFramesPerSecond = report.frames.map(Double.init)
        }
        if case .value(let text) = await ask(.readBlocked, limit: half),
           let report = try? JSONDecoder().decode(BlockedReport.self, from: Data(text.utf8)) {
            cached.network.blockedRequests = report.total
            cached.network.blockedHosts = Self.sorted(report.hosts)
            cached.network.navigationGuard = report.guarded
            guardedNavigations = (report.navigations, report.navigationHosts)
        }
    }

    private static func sorted(_ counts: [String: Int]) -> [WebStatus.HostCount] {
        counts.map { WebStatus.HostCount(host: $0.key, count: $0.value) }
            .sorted { ($1.count, $0.host) < ($0.count, $1.host) }
    }

    /// A page whose process hangs answers no script. One missed check shows as `unresponsive`;
    /// after the second in a row the renderer reports a failure and the session rebuilds it.
    public func checkHealth() async {
        guard !tornDown, loaded, terminated == nil else { return }
        switch await ask(.alive, limit: configuration.healthLimit) {
        case .value, .scriptError:
            missedHealthChecks = 0
        case .timedOut:
            missedHealthChecks += 1
            log("the page did not answer a health check (\(missedHealthChecks) in a row)")
            if missedHealthChecks >= 2 {
                hung = true
                terminated = "the page stopped answering (two health checks in a row)"
            }
        case .gone:
            break
        }
    }

    // MARK: Script evaluation

    private enum Evaluation: Sendable {
        case value(String)
        case scriptError(String)
        case timedOut
        case gone
    }

    /// Asks the running page for one of the operations of `WebScripts.Operation` and returns
    /// its answer, through the courier: no user gesture reaches the page. Never waits longer
    /// than `limit` seconds: the answer of a page whose process hangs never comes. Nothing that
    /// waits holds the web view: the waiting continuation is kept by the renderer, the courier
    /// holds the renderer weakly, and teardown ends every question that still waits (`.gone`).
    private func ask(_ operation: WebScripts.Operation, limit: TimeInterval) async -> Evaluation {
        guard !tornDown else { return .gone }
        evaluationCounter += 1
        let token = evaluationCounter
        let result = await Deadline.run(seconds: limit) { @MainActor [weak self] () -> Evaluation in
            await withCheckedContinuation { (continuation: CheckedContinuation<Evaluation, Never>) in
                guard let self, !self.tornDown else {
                    continuation.resume(returning: .gone)
                    return
                }
                self.pendingEvaluations[token] = continuation
                self.pendingCommands[token] = self.courier.send(operation) { [weak self] outcome in
                    let answer: Evaluation
                    switch outcome {
                    case .value(let value): answer = .value(value)
                    case .failed(let reason): answer = .scriptError(reason)
                    case .dropped: answer = .timedOut
                    }
                    self?.endEvaluation(token, answer)
                }
            }
        }
        // At the deadline the continuation is still waiting; it is ended here, not left behind.
        endEvaluation(token, .timedOut)
        return result ?? .timedOut
    }

    /// Evaluates script text in the page. For the tests only (`evaluateForTesting`): WebKit runs
    /// such a script as a user gesture, which is why the agent itself never does this.
    private func evaluate(_ script: String, in world: WKContentWorld = .page, limit: TimeInterval) async -> Evaluation {
        guard !tornDown else { return .gone }
        evaluationCounter += 1
        let token = evaluationCounter
        let result = await Deadline.run(seconds: limit) { @MainActor [weak self] () -> Evaluation in
            await withCheckedContinuation { (continuation: CheckedContinuation<Evaluation, Never>) in
                guard let self, !self.tornDown else {
                    continuation.resume(returning: .gone)
                    return
                }
                self.pendingEvaluations[token] = continuation
                self.webView.evaluateJavaScript(script, in: nil, in: world) { [weak self] result in
                    let answer: Evaluation
                    switch result {
                    case .success(let value): answer = .value((value as? String) ?? String(describing: value))
                    case .failure(let error): answer = .scriptError(error.localizedDescription)
                    }
                    self?.endEvaluation(token, answer)
                }
            }
        }
        // At the deadline the continuation is still waiting; it is ended here, not left behind.
        endEvaluation(token, .timedOut)
        return result ?? .timedOut
    }

    private func endEvaluation(_ token: Int, _ answer: Evaluation) {
        // A question the page has not answered by now is withdrawn from the courier.
        if let command = pendingCommands.removeValue(forKey: token), case .timedOut = answer { courier.forget(command) }
        pendingEvaluations.removeValue(forKey: token)?.resume(returning: answer)
    }

    // MARK: Target

    /// The web view fills the window and resizes with it; WebKit draws at the window's backing
    /// scale and is not limited to a frame rate (README, "Scale"). Nothing to do.
    public func targetChanged(_ target: RenderTarget) {}

    /// For the tests: the process that was found for the page.
    var contentProcessForTesting: WebKitProcesses.Identity? { contentProcess }

    /// For the tests: how often the page asked the courier for work, how many messages the
    /// courier refused, and one operation asked of the page as the renderer asks it.
    var courierCounts: (polls: Int, refused: Int) { (courier.polls, courier.refusedMessages) }

    func askForTesting(_ operation: WebScripts.Operation, limit: TimeInterval = 5) async -> String {
        switch await ask(operation, limit: limit) {
        case .value(let text): return text
        case .scriptError(let reason): return "failed: \(reason)"
        case .timedOut: return "timed out"
        case .gone: return "gone"
        }
    }

    /// For the tests: the web view, to see when it is released.
    var webViewForTesting: WKWebView { webView }

    /// For the tests: how many requests the scheme handler answered with a file, and how many it refused.
    var servedRequests: (answered: Int, refused: Int) { (handler.answered, handler.refused) }
    /// For the tests: the same with the counts of the preset's root.
    var fileCounts: WebStatus.Files { handler.counts }

    /// For the tests: how many navigations the delegate refused, and how many the guard in the page stopped.
    var refusalCounts: (delegate: Int, guarded: Int) { (refusedTotal, guardedNavigations.total) }

    /// For the tests: evaluates a script in the page and returns its string result, or nil.
    func evaluateForTesting(_ script: String, limit: TimeInterval = 5) async -> String? {
        if case .value(let text) = await evaluate(script, limit: limit) { return text }
        return nil
    }

    // MARK: Teardown

    public func teardown() {
        guard !tornDown else { return }
        tornDown = true
        deliveryTask?.cancel()
        deliveryTask = nil
        finishLoad("the wallpaper was replaced")
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        handler.stopAll()
        sink?.stop()
        let scripts = webView.configuration.userContentController
        scripts.removeAllUserScripts()
        scripts.removeAllContentRuleLists()
        // The page's request for work is answered, and the controller lets go of the courier.
        courier.close()
        scripts.removeAllScriptMessageHandlers()
        webView.removeFromSuperview()
        container.layer?.contents = nil
        container.removeFromSuperview()
        // Everything that still waits for the page is told it is gone, so nothing keeps the
        // renderer or its web view alive until a page that hangs answers.
        let waiting = pendingEvaluations
        pendingEvaluations.removeAll()
        pendingCommands.removeAll()
        for continuation in waiting.values { continuation.resume(returning: .gone) }
        WebContentClaims.release(ObjectIdentifier(self))
        endContentProcess()
    }

    /// WebKit does not end a web content process whose page hangs when its web view goes away;
    /// it keeps running, at full speed for a busy loop, until the page lets go (measured,
    /// NOTES.md). The process of this page is a process of the agent's own user, so it is ended
    /// here: at once when the page did not answer a health check, and otherwise only if it is
    /// still there a little later and still working (`WebContentClaims.endIfItKeepsWorking`).
    private func endContentProcess() {
        guard let contentProcess else { return }
        let unanswered = hung || missedHealthChecks > 0
        if unanswered, !WebContentClaims.isClaimed(contentProcess) {
            if WebKitProcesses.kill(contentProcess) {
                log("ended its web content process \(contentProcess.pid), whose page did not answer")
            }
        } else {
            WebContentClaims.endIfItKeepsWorking(contentProcess, log: configuration.log)
        }
    }

    // MARK: Navigation

    private func refuse(_ url: URL?, what: String) {
        let host = url?.host ?? url?.scheme.map { "\($0):" } ?? "(none)"
        refusedTotal += 1
        if refusedHosts[host] != nil || refusedHosts.count < 64 {
            refusedHosts[host, default: 0] += 1
        } else {
            refusedHosts["(other hosts)", default: 0] += 1
        }
        if refusedTotal <= 20 { log("refused \(what) to \(host)") }
    }

    private func isOwn(_ url: URL) -> Bool {
        url.scheme?.lowercased() == WebItemIdentity.scheme && url.host?.lowercased() == configuration.identity.host
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.shouldPerformDownload {
            refuse(url, what: "a download")
            return .cancel
        }
        // No target frame means a new window, which a wallpaper never gets.
        guard let target = navigationAction.targetFrame else {
            refuse(url, what: "a new window")
            return .cancel
        }
        if isOwn(url) { return .allow }
        if !target.isMainFrame {
            switch url.scheme?.lowercased() {
            case "about", "data", "blob":
                return .allow
            case "http", "https":
                if configuration.allowNetwork || !configuration.defences.contains(.navigationPolicy) { return .allow }
            default:
                break
            }
        }
        // The page itself never leaves the item, with or without network access.
        refuse(url, what: target.isMainFrame ? "a navigation of the page" : "a navigation of a frame")
        return .cancel
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // What cannot be shown would become a download.
        guard navigationResponse.canShowMIMEType else {
            refuse(navigationResponse.response.url, what: "a download")
            return .cancel
        }
        return .allow
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navigation === initialNavigation { committed = true }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation === initialNavigation { finishLoad(nil) }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if navigation === initialNavigation { finishLoad(error.localizedDescription) }
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if navigation === initialNavigation { finishLoad(error.localizedDescription) }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        log("the web content process ended")
        if !loaded { finishLoad("the web content process ended") }
        terminated = "the web content process ended unexpectedly"
    }

    // MARK: Windows, capture, files

    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        refuse(navigationAction.request.url, what: "a new window")
        return nil
    }

    public func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        log("refused camera or microphone access")
        return .deny
    }

    public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                        initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        nil
    }
}

/// The view a web renderer hands to the window. It can show its subviews (the web view)
/// mirrored left to right: a transform of its layer's sublayers, kept right through every layout.
final class WebContainerView: NSView {
    var mirrored = false {
        didSet { applyMirror() }
    }

    override func layout() {
        super.layout()
        applyMirror()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        applyMirror()
    }

    private func applyMirror() {
        guard let layer else { return }
        var transform = CATransform3DIdentity
        if mirrored {
            // A sublayer transform works around the layer's anchor point, which AppKit puts where
            // it likes for a view's layer; the axis of the mirror is the middle of the view.
            let offset = bounds.width * (0.5 - layer.anchorPoint.x)
            transform = CATransform3DScale(CATransform3DMakeTranslation(2 * offset, 0, 0), -1, 1, 1)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        CATransaction.commit()
    }
}
