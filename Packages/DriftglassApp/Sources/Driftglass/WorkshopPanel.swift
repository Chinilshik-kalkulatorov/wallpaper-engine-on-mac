import AppKit
import DriftglassCore
import WebKit

// The tab «Мастерская»: the public Workshop pages of Wallpaper Engine in a web view.
//
// What holds here (the rules themselves are `WorkshopSite` in DriftglassCore, one allow-list):
//   - the web view has a data store of its own that is not persistent: nothing a page stores
//     outlives the window, and no other web view of the application shares it;
//   - a page is loaded only when `WorkshopSite.classify` says it is a Workshop page of Wallpaper
//     Engine; everything a page asks for goes through a content rule list made from the same
//     allow-list, and without that list no page is loaded at all;
//   - sign-in pages are not loaded, `steam://` links are not opened, nothing is downloaded and no
//     window is opened;
//   - NO script of the application runs in a page. The address and the title are read from the
//     web view itself (`url`, `title`); nothing else of a page is read.

/// The web view of the tab. Its context menu offers nothing that this tab refuses anyway.
@MainActor
final class WorkshopWebView: WKWebView {
    private static let refusedMenuItems: Set<String> = [
        "WKMenuItemIdentifierDownloadImage", "WKMenuItemIdentifierDownloadLinkedFile", "WKMenuItemIdentifierDownloadMedia",
        "WKMenuItemIdentifierOpenLinkInNewWindow", "WKMenuItemIdentifierOpenImageInNewWindow", "WKMenuItemIdentifierOpenMediaInNewWindow",
        "WKMenuItemIdentifierOpenFrameInNewWindow", "WKMenuItemIdentifierShareMenu", "WKMenuItemIdentifierAddHighlightToCurrentQuickNote",
        "WKMenuItemIdentifierAddHighlightToNewQuickNote",
    ]

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        for item in menu.items where WorkshopWebView.refusedMenuItems.contains(item.identifier?.rawValue ?? "") {
            menu.removeItem(item)
        }
        super.willOpenMenu(menu, with: event)
    }
}

@MainActor
final class WorkshopPanel: BackgroundView, WKNavigationDelegate, WKUIDelegate {
    enum State: Equatable {
        /// The tab was never opened: no web view exists and nothing was loaded.
        case idle
        /// The rule list is being installed.
        case preparing
        case ready
        /// The rule list could not be installed; no page is loaded.
        case failed(String)
    }

    let backButton = NSButton(title: Text.workshopBack, target: nil, action: nil)
    let forwardButton = NSButton(title: Text.workshopForward, target: nil, action: nil)
    let reloadButton = NSButton(title: Text.workshopReload, target: nil, action: nil)
    let homeButton = NSButton(title: Text.workshopHome, target: nil, action: nil)
    /// The address of the page. It can be read and copied, not edited.
    let addressField = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()

    /// The bar of an item page.
    let bar = NSStackView()
    let barStatusLabel = NSTextField(wrappingLabelWithString: "")
    let addButton = NSButton(title: Text.buttonWorkshopAdd, target: nil, action: nil)
    let copyButton = NSButton(title: Text.buttonCopyCommand, target: nil, action: nil)
    let collectionButton = NSButton(title: Text.buttonImportCollection, target: nil, action: nil)
    let barNoteLabel = NSTextField(wrappingLabelWithString: Text.workshopBarNote)

    /// What was refused last, or why a page did not load.
    let noteLabel = NSTextField(wrappingLabelWithString: "")
    /// Shown in place of the page until there is one.
    let placeholderLabel = NSTextField(wrappingLabelWithString: Text.workshopIntro)
    /// The diagnostic line: what was stopped.
    let diagnosticLabel = NSTextField(wrappingLabelWithString: "")
    private let webContainer = NSView()

    private(set) var webView: WorkshopWebView?
    private(set) var state: State = .idle
    private(set) var blocked = WorkshopBlockLog()
    /// Navigations of the page itself that were let through, for the self-test.
    private(set) var allowedPages = 0
    /// The site that is shown. Set before the tab is first opened (the self-test names a stub).
    var site = WorkshopSite()
    /// Answers the scheme of a stub site (the self-test). Nil for the real site.
    var schemeHandler: (any WKURLSchemeHandler)?
    /// Where WebKit keeps the compiled rule list.
    var rulesDirectory: URL?
    var onAction: ((AppModel.Action) -> Void)?
    private var observations: [NSKeyValueObservation] = []
    private var reported: (address: String, title: String)?
    /// The last address of the web view that is a page of the tab.
    private var lastAllowed: URL?
    /// The address the web view is being taken away from, so that it is counted once.
    private var leaving: String?
    private var keepNoteOnce = false
    private var shownBar: WorkshopBar?
    private var shownBusy = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        renderControls()
        renderDiagnostics()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    // MARK: - Layout

    private func build() {
        for (button, action, tip) in [(backButton, #selector(goBack(_:)), Text.workshopBackTip), (forwardButton, #selector(goForward(_:)), Text.workshopForwardTip),
                                      (reloadButton, #selector(reloadPage(_:)), Text.workshopReloadTip), (homeButton, #selector(goHome(_:)), Text.workshopHomeTip)] {
            button.target = self
            button.action = action
            button.toolTip = tip
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        addressField.isSelectable = true
        addressField.lineBreakMode = .byTruncatingMiddle
        addressField.textColor = .secondaryLabelColor
        addressField.toolTip = Text.workshopAddressTip
        addressField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addressField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let toolbar = NSStackView(views: [backButton, forwardButton, reloadButton, homeButton, addressField, spinner])
        toolbar.orientation = .horizontal
        toolbar.spacing = 8

        for (button, action, tip) in [(addButton, #selector(add(_:)), Text.workshopAddTip), (copyButton, #selector(copyCommand(_:)), Text.workshopCopyTip),
                                      (collectionButton, #selector(importCollection(_:)), Text.workshopCollectionTip)] {
            button.target = self
            button.action = action
            button.toolTip = tip
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        barStatusLabel.maximumNumberOfLines = 2
        barStatusLabel.isSelectable = true
        barStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        barNoteLabel.font = NSFont.systemFont(ofSize: 11)
        barNoteLabel.textColor = .secondaryLabelColor
        barNoteLabel.maximumNumberOfLines = 2
        barNoteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [addButton, copyButton, collectionButton, barNoteLabel])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.alignment = .centerY
        bar.orientation = .vertical
        bar.alignment = .leading
        bar.spacing = 6
        bar.addArrangedSubview(barStatusLabel)
        bar.addArrangedSubview(buttons)
        bar.isHidden = true

        noteLabel.textColor = .systemOrange
        noteLabel.maximumNumberOfLines = 3
        noteLabel.isSelectable = true
        noteLabel.isHidden = true
        noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        webContainer.translatesAutoresizingMaskIntoConstraints = false
        webContainer.wantsLayer = true
        webContainer.layer?.borderWidth = 1
        webContainer.layer?.borderColor = NSColor.separatorColor.cgColor
        webContainer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        webContainer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .vertical)
        placeholderLabel.alignment = .center
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(placeholderLabel)

        diagnosticLabel.font = NSFont.systemFont(ofSize: 11)
        diagnosticLabel.textColor = .secondaryLabelColor
        diagnosticLabel.maximumNumberOfLines = 2
        diagnosticLabel.isSelectable = true
        diagnosticLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let column = NSStackView(views: [toolbar, bar, noteLabel, webContainer, diagnosticLabel])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        var constraints = [
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            placeholderLabel.centerXAnchor.constraint(equalTo: webContainer.centerXAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: webContainer.centerYAnchor),
            placeholderLabel.widthAnchor.constraint(lessThanOrEqualTo: webContainer.widthAnchor, constant: -80),
            webContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ]
        for row in [toolbar, bar, noteLabel, webContainer, diagnosticLabel] as [NSView] {
            constraints.append(row.widthAnchor.constraint(equalTo: column.widthAnchor))
        }
        constraints.append(buttons.widthAnchor.constraint(equalTo: bar.widthAnchor))
        NSLayoutConstraint.activate(constraints)
    }

    // MARK: - Starting

    /// Called when the tab is shown. The first time it installs the rule list, makes the web view
    /// and loads the front page of the Workshop; until then the application has asked the network
    /// for nothing on behalf of this tab.
    func activate() {
        guard state == .idle else { return }
        state = .preparing
        placeholderLabel.stringValue = Text.workshopLoading
        let site = self.site
        let directory = rulesDirectory
        Task { [weak self] in
            let result = await WorkshopPanel.installRules(site: site, directory: directory)
            guard let self else { return }
            switch result {
            case .success(let rules):
                self.makeWebView(rules: rules)
                self.state = .ready
                self.goHome(nil)
            case .failure(let failure):
                // Without the rules a page could load from anywhere: none is loaded.
                self.state = .failed(failure.text)
                self.placeholderLabel.stringValue = Text.workshopRulesFailed(failure.text)
                self.placeholderLabel.textColor = .systemRed
            }
            self.renderControls()
        }
    }

    struct RulesFailure: Error {
        let text: String
    }

    /// Compiles the rule list of the site (or takes the compilation of an earlier run of the same
    /// rules) and removes the compilations of other rules.
    static func installRules(site: WorkshopSite, directory: URL?) async -> Result<WKContentRuleList, RulesFailure> {
        let store: WKContentRuleListStore
        if let directory {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return .failure(RulesFailure(text: error.localizedDescription))
            }
            guard let made = WKContentRuleListStore(url: directory) else {
                return .failure(RulesFailure(text: "WKContentRuleListStore"))
            }
            store = made
        } else {
            store = .default()
        }
        let identifier = site.contentRulesIdentifier
        if let known = await store.availableIdentifiers() {
            for old in known where old != identifier && old.hasPrefix("driftglass-workshop-") {
                try? await store.removeContentRuleList(forIdentifier: old)
            }
            if known.contains(identifier), let existing = try? await store.contentRuleList(forIdentifier: identifier) {
                return .success(existing)
            }
        }
        do {
            guard let compiled = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: site.contentRulesJSON) else {
                return .failure(RulesFailure(text: "WebKit"))
            }
            return .success(compiled)
        } catch {
            return .failure(RulesFailure(text: error.localizedDescription))
        }
    }

    private func makeWebView(rules: WKContentRuleList) {
        let configuration = WKWebViewConfiguration()
        // A store of this tab alone, kept in memory only.
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(rules)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        // A generic client name: what Safari says, nothing about this Mac or its owner.
        configuration.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15"
        if let schemeHandler, site.scheme != "https" {
            configuration.setURLSchemeHandler(schemeHandler, forURLScheme: site.scheme)
        }
        let web = WorkshopWebView(frame: webContainer.bounds, configuration: configuration)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false
        web.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: webContainer.topAnchor, constant: 1),
            web.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor, constant: -1),
            web.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor, constant: 1),
            web.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor, constant: -1),
        ])
        placeholderLabel.isHidden = true
        webView = web
        // The address and the title, read from the web view; nothing is read from the page.
        let changed: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated { self?.pageChanged() }
        }
        observations = [
            web.observe(\.url) { _, _ in changed() },
            web.observe(\.title) { _, _ in changed() },
            web.observe(\.canGoBack) { _, _ in changed() },
            web.observe(\.canGoForward) { _, _ in changed() },
            web.observe(\.isLoading) { _, _ in changed() },
        ]
    }

    // MARK: - Drawing

    private func pageChanged() {
        renderControls()
        guard let web = webView, let url = web.url else { return }
        let address = url.absoluteString
        guard !address.isEmpty else { return }
        // A page can change its own address without a navigation (the history interface of
        // scripts), and no policy is asked then. An address that is not shown here is left at
        // once: back to the last page that is.
        let kind = site.classify(url)
        if kind.isAllowed {
            lastAllowed = url
        } else if url.scheme?.lowercased() != "about" {
            // While a navigation is under way the address is the one that was asked for; the
            // navigation policy decides about that one, and this is looked at again when it ends.
            if web.isLoading { return }
            if leaving != address {
                leaving = address
                refusePage(kind, url)
                keepNoteOnce = true
                _ = web.load(URLRequest(url: lastAllowed ?? site.home))
            }
            return
        }
        leaving = nil
        let title = web.title ?? ""
        if reported?.address == address, reported?.title == title { return }
        reported = (address, title)
        onAction?(.workshopVisited(address: address, title: title))
    }

    private func renderControls() {
        let web = webView
        backButton.isEnabled = web?.canGoBack ?? false
        forwardButton.isEnabled = web?.canGoForward ?? false
        reloadButton.isEnabled = web != nil
        homeButton.isEnabled = web != nil
        addressField.stringValue = web?.url?.absoluteString ?? ""
        if web?.isLoading == true {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }

    private func renderDiagnostics() {
        let line = Text.workshopBlockedLine(blocked)
        diagnosticLabel.stringValue = line
        diagnosticLabel.toolTip = line
    }

    private func show(note: String?) {
        noteLabel.stringValue = note ?? ""
        noteLabel.isHidden = note == nil
    }

    /// The note that is shown now; nil for none.
    var note: String? { noteLabel.isHidden ? nil : noteLabel.stringValue }

    /// The bar follows the model: it exists only for the page of one Workshop file.
    /// True when the web view is the fallback of the native grid («Показать страницы Steam здесь»).
    var subscribeMode = false {
        didSet {
            guard subscribeMode != oldValue else { return }
            shownBusy = !shownBusy
        }
    }

    func update(model: AppModel) {
        let page = model.workshopPage
        // The bar belongs to the page the web view shows now, not to one the model still remembers.
        let current = webView?.url.map { site.classify($0) }
        let shown = page?.bar.flatMap { bar in current?.itemID == bar.id ? bar : nil }
        guard shown != shownBar || model.isBusy != shownBusy else { return }
        shownBar = shown
        shownBusy = model.isBusy
        guard let shown else {
            bar.isHidden = true
            return
        }
        bar.isHidden = false
        barStatusLabel.stringValue = shown.status
        barStatusLabel.toolTip = shown.status
        addButton.isHidden = !shown.showsAdd
        if subscribeMode {
            // Increment 11: the pages of Steam shown here are the fallback of the native grid, and
            // the button of the bar subscribes as the grid does (the console line is not offered).
            addButton.title = Text.menuSubscribe
            addButton.isEnabled = shown.canSubscribe && !model.isBusy
            addButton.toolTip = shown.subscribeDisabledReason ?? Text.workshopSubscribeTip
        } else {
            addButton.title = Text.buttonWorkshopAdd
            addButton.isEnabled = shown.canAdd && !model.isBusy
            addButton.toolTip = shown.addDisabledReason ?? Text.workshopAddTip
        }
        copyButton.isHidden = !shown.showsAdd || subscribeMode
        copyButton.isEnabled = shown.canCopyCommand
        collectionButton.isHidden = !shown.showsCollection
        collectionButton.isEnabled = shown.canImportCollection && !model.isBusy
    }

    // MARK: - Controls

    @objc func goBack(_ sender: Any?) { _ = webView?.goBack() }
    @objc func goForward(_ sender: Any?) { _ = webView?.goForward() }

    @objc func reloadPage(_ sender: Any?) {
        guard let web = webView else { return }
        // A page that never arrived has nothing to load again: the front page is asked for.
        if web.url == nil { goHome(nil) } else { _ = web.reload() }
    }

    @objc func goHome(_ sender: Any?) {
        show(note: nil)
        if let pending = pendingAddress {
            pendingAddress = nil
            open(pending)
            return
        }
        _ = webView?.load(URLRequest(url: site.home))
    }

    /// An address the panel was asked to show before the tab was ready.
    private(set) var pendingAddress: URL?

    /// Shows a Workshop address the window asks for (the item page, the author's files, the
    /// search for presets): only an address the site shows as a page; before the tab is ready it
    /// is kept and loaded instead of the front page.
    func open(_ address: URL) {
        switch site.classify(address) {
        case .home, .browse, .item: break
        default:
            show(note: Text.workshopAddressRefused)
            return
        }
        guard state == .ready, let web = webView else {
            pendingAddress = address
            activate()
            return
        }
        show(note: nil)
        _ = web.load(URLRequest(url: address))
    }

    /// «В список загрузки», or «Подписаться» when the tab is the fallback of the native grid.
    @objc func add(_ sender: Any?) {
        if subscribeMode, let id = shownBar?.id {
            onAction?(.workshopSubscribe([id]))
        } else {
            onAction?(.workshopAdd)
        }
    }
    @objc func copyCommand(_ sender: Any?) { onAction?(.workshopCopyCommand) }
    @objc func importCollection(_ sender: Any?) { onAction?(.workshopImportCollection) }

    // MARK: - What is refused

    private func refuse(_ kind: WorkshopBlockLog.Kind, _ url: URL?, note: String?) {
        var host = url?.host
        if kind == .steamLink { host = "steam://" }
        blocked.note(kind, host: host)
        renderDiagnostics()
        if let note { show(note: note) }
    }

    /// A navigation of the page itself to an address that is not shown here.
    private func refusePage(_ address: WorkshopAddress, _ url: URL, newWindow: Bool = false) {
        switch address {
        case .signIn:
            refuse(.signIn, url, note: Text.workshopNoSignIn)
        case .steamLink:
            refuse(.steamLink, url, note: Text.workshopNoSteamLinks)
        case .outside(let reason):
            refuse(newWindow ? .newWindow : .outsidePage, url, note: newWindow ? Text.workshopNoNewWindow : Text.workshopOutside(reason))
        case .home, .browse, .item:
            // A page of the Workshop itself: the note must not say it leads outside.
            refuse(.newWindow, url, note: Text.workshopNoNewWindowHere)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.shouldPerformDownload {
            refuse(.download, url, note: Text.workshopNoDownload)
            return .cancel
        }
        let address = site.classify(url)
        guard let target = navigationAction.targetFrame else {
            // A link or a script that asks for a window of its own. No window is ever made: a
            // Workshop page is shown here instead (a script of the page could load it in the tab
            // by setting its address just as well), everything else is refused.
            if address.isAllowed {
                show(note: nil)
                _ = webView.load(URLRequest(url: url))
            } else {
                refusePage(address, url, newWindow: true)
            }
            return .cancel
        }
        if target.isMainFrame {
            guard address.isAllowed else {
                refusePage(address, url)
                return .cancel
            }
            allowedPages += 1
            // A new page the owner asked for takes the last note away; a reload keeps it.
            if keepNoteOnce {
                // The page that is loaded now replaces one that was just refused: its note stays.
                keepNoteOnce = false
            } else if navigationAction.navigationType != .reload {
                show(note: nil)
            }
            return .allow
        }
        // A frame inside a page.
        switch (url.scheme ?? "").lowercased() {
        case "about", "data", "blob":
            return .allow
        default:
            break
        }
        if site.allowsResource(url) { return .allow }
        refuse(address == .signIn ? .signIn : .frame, url, note: nil)
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // What cannot be shown would become a download.
        guard navigationResponse.canShowMIMEType else {
            refuse(.download, navigationResponse.response.url, note: Text.workshopNoDownload)
            return .cancel
        }
        return .allow
    }

    /// No name and no password is ever asked for or sent.
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust { return (.performDefaultHandling, nil) }
        return (.cancelAuthenticationChallenge, nil)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { pageChanged() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { pageChanged() }

    private func failed(_ error: any Error) {
        let failure = error as NSError
        // A navigation this tab cancelled itself is no failure of a page.
        if failure.domain == NSURLErrorDomain, failure.code == NSURLErrorCancelled { return }
        if failure.domain == "WebKitErrorDomain", failure.code == 102 { return }
        show(note: Text.workshopLoadFailed(failure.localizedDescription))
        renderControls()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        show(note: Text.workshopProcessEnded)
        renderControls()
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        // The navigation policy has decided already; should WebKit ask all the same, no window is
        // made, and the page goes where the policy would have sent it.
        guard let url = navigationAction.request.url else {
            refuse(.newWindow, nil, note: Text.workshopNoNewWindow)
            return nil
        }
        let address = site.classify(url)
        if address.isAllowed {
            show(note: nil)
            _ = webView.load(URLRequest(url: url))
        } else {
            refusePage(address, url, newWindow: true)
        }
        return nil
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        .deny
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        nil
    }

    // A page gets no panel of the application: an alert is dismissed, a question answered "no".
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {}

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        false
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        nil
    }
}
