// A look at the real Workshop pages, by hand: which hosts a page loads from, and whether it still
// works when everything outside the allow-list of the tab «Мастерская» is blocked.
//
// This is a tool of the developers, not a part of the application. It loads ONE address of the
// public Workshop in a web view that is never shown (a store that is not kept, a generic client
// name, no sign-in, nothing of this Mac or its owner in any request), waits, and prints:
//   - the address and the title the web view ends on;
//   - every host the page loaded something from, with the number of requests and their kinds
//     (from the page's own resource timing; unlike the application, this tool does run a script
//     in the page, which is why it is a separate tool);
//   - how many pictures of the page arrived and how many did not;
//   - with --rules: the same under the content rule list of the application, so the two runs
//     can be compared.
//
// Usage (compile under the build lock, run without it):
//   tools/with-build-lock.sh swiftc -O -o "$DIR/workshop-look" tools/app-workshop-look.swift
//   "$DIR/workshop-look" [--url <address>] [--rules <rules.json>] [--png <file>] [--seconds 14] [--size 1180x900]
//                          [--click <text>]   afterwards click the first link or button with exactly that text, or
//                                             the first link whose address contains it, and
//                                             say where the web view ends and whether a navigation was asked for
// The rules of the application as JSON:  Driftglass --workshop-rules > rules.json
//
// Exit status: 0 when a page was loaded, 1 when not, 64 for a wrong call.

import AppKit
import WebKit

@MainActor
final class Look: NSObject, WKNavigationDelegate {
    let web: WKWebView
    let window: NSWindow
    let seconds: Double
    let png: URL?
    var failure: String?
    var finished = false
    var refused: [String] = []
    /// Main-frame navigations the policy was asked about, in order.
    var decisions: [String] = []
    /// Text of a link address to click after the page has loaded (--click).
    var click: String?

    init(rules: WKContentRuleList?, size: NSSize, seconds: Double, png: URL?) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15"
        if let rules { configuration.userContentController.add(rules) }
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        // A window that is never ordered in: nothing appears on the screen.
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height), styleMask: [.borderless],
                          backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = web
        self.seconds = seconds
        self.png = png
        super.init()
        web.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.targetFrame?.isMainFrame ?? true { decisions.append(url.absoluteString) }
        let scheme = (url.scheme ?? "").lowercased()
        // The main frame stays on the public pages of the community site; nothing that signs in.
        if navigationAction.targetFrame?.isMainFrame ?? true {
            let host = (url.host ?? "").lowercased()
            let first = url.path.split(separator: "/").first.map { $0.lowercased() } ?? ""
            if scheme != "https" || host != "steamcommunity.com" || ["login", "openid", "oauth", "join", "my"].contains(first) {
                refused.append(url.absoluteString)
                return .cancel
            }
        }
        if navigationAction.shouldPerformDownload { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failure = error.localizedDescription }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failure = error.localizedDescription
    }

    private func evaluate(_ script: String) async -> Any? {
        await withCheckedContinuation { continuation in
            web.evaluateJavaScript(script) { value, _ in
                nonisolated(unsafe) let value = value
                continuation.resume(returning: value)
            }
        }
    }

    func run(url: URL) async -> Int32 {
        _ = web.load(URLRequest(url: url))
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, failure == nil {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        if let click {
            // The hand of the developer on the page: the first link whose address contains the text.
            let before = web.url?.absoluteString ?? ""
            let asked = decisions.count
            let found = await evaluate("""
            (function () { var links = document.links, index;
              var buttons = document.querySelectorAll('a, button, [role=button], [role=link]');
              for (index = 0; index < buttons.length; index += 1) {
                if (String(buttons[index].innerText || '').trim() === '\(click.replacingOccurrences(of: "'", with: ""))') {
                  buttons[index].click(); return 'the element with that text: ' + buttons[index].tagName + ' ' + String(buttons[index].href || ''); } }
              for (index = 0; index < links.length; index += 1) {
                if (String(links[index].getAttribute('href') || '').indexOf('\(click.replacingOccurrences(of: "'", with: ""))') >= 0) {
                  var address = String(links[index].href); links[index].click(); return address; } }
              return ''; })()
            """) as? String ?? ""
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            print("clicked the first link containing \"\(click)\": \(found.isEmpty ? "none found" : found)")
            print("  address before: \(before)")
            print("  address after:  \(web.url?.absoluteString ?? "no page")")
            print("  navigations the policy was asked about since the click: \(decisions.dropFirst(asked).map { $0 })")
        }
        print("asked for: \(url.absoluteString)")
        print("ended on:  \(web.url?.absoluteString ?? "no page")")
        print("title:     \(web.title ?? "")")
        print("finished loading: \(finished)\(failure.map { "; failure: \($0)" } ?? "")")
        for address in refused { print("main-frame navigation refused by this tool: \(address)") }
        let listing = """
        (function () { try {
          var hosts = {}, index, entries = performance.getEntriesByType('resource');
          // Plain loops: some of the pages replace the array helpers with their own.
          for (index = 0; index < entries.length; index += 1) {
            var entry = entries[index], host = '';
            try { host = new URL(entry.name).host; } catch (error) { host = '(not an address)'; }
            var slot = hosts[host] || (hosts[host] = { count: 0, kinds: {} });
            slot.count += 1;
            slot.kinds[entry.initiatorType] = (slot.kinds[entry.initiatorType] || 0) + 1;
          }
          var arrived = 0, missing = 0, missingHosts = {};
          for (index = 0; index < document.images.length; index += 1) {
            var image = document.images[index];
            if (!image.currentSrc) { continue; }
            if (image.complete && image.naturalWidth > 0) { arrived += 1; continue; }
            missing += 1;
            try { var imageHost = new URL(image.currentSrc).host; missingHosts[imageHost] = (missingHosts[imageHost] || 0) + 1; } catch (error) {}
          }
          var frames = [], found = document.querySelectorAll('iframe');
          for (index = 0; index < found.length; index += 1) { frames.push(String(found[index].src)); }
          var report = { hosts: hosts, arrived: arrived, missing: missing, missingHosts: missingHosts, frames: frames,
                         links: document.links.length, text: (document.body ? document.body.innerText.length : 0),
                         styles: document.styleSheets.length };
          // The pages' own toJSON helpers are kept out of it.
          var plain = Object.prototype.toJSON, list = Array.prototype.toJSON;
          delete Object.prototype.toJSON; delete Array.prototype.toJSON;
          var text = JSON.stringify(report);
          if (plain) { Object.prototype.toJSON = plain; } if (list) { Array.prototype.toJSON = list; }
          return text;
        } catch (error) { return 'ERROR ' + error; } })()
        """
        if let text = await evaluate(listing) as? String, let data = text.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let hosts = (parsed["hosts"] as? [String: [String: Any]]) ?? [:]
            print("hosts the page loaded from (resource timing):")
            for (host, slot) in hosts.sorted(by: { (($0.value["count"] as? Int) ?? 0, $1.key) > (($1.value["count"] as? Int) ?? 0, $0.key) }) {
                let kinds = ((slot["kinds"] as? [String: Int]) ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
                print("  \(String(format: "%4d", (slot["count"] as? Int) ?? 0))  \(host)  (\(kinds))")
            }
            print("pictures arrived: \(parsed["arrived"] ?? "?"), not arrived: \(parsed["missing"] ?? "?") \(parsed["missingHosts"] ?? [:])")
            print("frames in the page: \(parsed["frames"] ?? [])")
            print("links: \(parsed["links"] ?? "?"), style sheets: \(parsed["styles"] ?? "?"), characters of text: \(parsed["text"] ?? "?")")
        } else {
            print("the page gave no listing of its resources: \(String(describing: await evaluate(listing)).prefix(300))")
        }
        if let png {
            let image: NSImage? = await withCheckedContinuation { continuation in
                web.takeSnapshot(with: nil) { image, _ in
                    continuation.resume(returning: image)
                }
            }
            if let tiff = image?.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let data = bitmap.representation(using: .png, properties: [:]),
               (try? data.write(to: png)) != nil {
                print("picture: \(png.path)")
            } else {
                print("no picture could be written")
            }
        }
        return web.url != nil && failure == nil ? 0 : 1
    }
}

func value(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

let address = value("--url") ?? "https://steamcommunity.com/app/431960/workshop/"
guard let url = URL(string: address), url.scheme == "https", url.host == "steamcommunity.com" else {
    FileHandle.standardError.write(Data("app-workshop-look: --url must be an https address on steamcommunity.com\n".utf8))
    exit(64)
}
let seconds = value("--seconds").flatMap(Double.init) ?? 14
var size = NSSize(width: 1180, height: 900)
if let text = value("--size") {
    let parts = text.split(separator: "x").compactMap { Double($0) }
    guard parts.count == 2, parts[0] >= 200, parts[1] >= 200 else {
        FileHandle.standardError.write(Data("app-workshop-look: --size wants <width>x<height>\n".utf8))
        exit(64)
    }
    size = NSSize(width: parts[0], height: parts[1])
}
let picture = value("--png").map { URL(fileURLWithPath: $0) }
let rulesFile = value("--rules")

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
Task { @MainActor in
    var rules: WKContentRuleList?
    var rulesDirectory: URL?
    if let rulesFile {
        guard let text = try? String(contentsOfFile: rulesFile, encoding: .utf8) else {
            FileHandle.standardError.write(Data("app-workshop-look: cannot read \(rulesFile)\n".utf8))
            exit(64)
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dg-workshop-look-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        rulesDirectory = directory
        guard let store = WKContentRuleListStore(url: directory),
              let compiled = try? await store.compileContentRuleList(forIdentifier: "look", encodedContentRuleList: text) else {
            try? FileManager.default.removeItem(at: directory)
            FileHandle.standardError.write(Data("app-workshop-look: WebKit did not take the rule list\n".utf8))
            exit(1)
        }
        rules = compiled
        print("with the rule list of \(rulesFile)")
    } else {
        print("without a rule list: everything the page asks for is loaded")
    }
    let look = Look(rules: rules, size: size, seconds: seconds, png: picture)
    look.click = value("--click")
    let status = await look.run(url: url)
    if let rulesDirectory { try? FileManager.default.removeItem(at: rulesDirectory) }
    exit(status)
}
application.run()
