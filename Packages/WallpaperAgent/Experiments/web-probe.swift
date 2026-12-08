// Experiment W1: what a WKWebView does for a page served through a custom URL scheme, before any
// of it was written into the package. Not part of the package build. No window is created: the
// web view is never put on screen.
//
//   tools/with-build-lock.sh swiftc -O Packages/WallpaperAgent/Experiments/web-probe.swift -o <scratch>/web-probe
//   <scratch>/web-probe [rules] [csp] [proxy] [foreign]
//
// `rules`, `csp` and `proxy` each switch one defence on. `proxy` gives the data store a proxy
// configuration that points at the probe's own server, to see whether WebKit sends its connections
// there. `foreign` makes the page ask for http://stray.driftglass.invalid:8080 instead of the
// local server (a name that never resolves), because requests to 127.0.0.1 are never sent to a proxy.
//
// It prints: whether the origin is a secure context, which capture and location interfaces exist,
// what the content rule list and the Content-Security-Policy header each stop (counted by a
// local server on 127.0.0.1), what requestAnimationFrame and timers do in a view without a window,
// where WebKit keeps the data store, and which helper processes appeared.
import AppKit
import Darwin
import Network
import WebKit

setvbuf(stdout, nil, _IONBF, 0)
let words = Set(CommandLine.arguments.dropFirst())
let useRules = words.contains("rules")
let useCSP = words.contains("csp")
let useProxy = words.contains("proxy")
let foreign = words.contains("foreign")

// MARK: local hit counter

final class HitServer: @unchecked Sendable {
    private let lock = NSLock()
    private var hits: [String] = []
    private(set) var port: UInt16 = 0
    private var descriptor: Int32 = -1

    func start() {
        descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        listen(descriptor, 64)
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        port = UInt16(bigEndian: bound.sin_port)
        let fd = descriptor
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { return }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = read(client, &buffer, buffer.count)
                if count > 0 {
                    let text = String(decoding: buffer[0..<count], as: UTF8.self)
                    let first = text.split(separator: "\r\n").first.map(String.init) ?? "?"
                    lock.lock(); hits.append(first); lock.unlock()
                }
                let body = "ok"
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                _ = reply.withCString { write(client, $0, strlen($0)) }
                close(client)
            }
        }
    }

    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return hits }
}

// MARK: scheme handler

@MainActor
final class ItemHandler: NSObject, WKURLSchemeHandler {
    let folder: URL
    let csp: String?
    var served: [String] = []

    init(folder: URL, csp: String?) {
        self.folder = folder
        self.csp = csp
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let name = String(url.path.dropFirst())
        let file = folder.appendingPathComponent(name)
        served.append("\(task.request.httpMethod ?? "?") \(url.absoluteString) range=\(task.request.value(forHTTPHeaderField: "Range") ?? "-")")
        guard let data = try? Data(contentsOf: file) else {
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/plain"])!
            task.didReceive(response)
            task.didReceive(Data("not found".utf8))
            task.didFinish()
            return
        }
        var headers = ["Content-Type": name.hasSuffix(".html") ? "text/html; charset=utf-8" : "application/octet-stream",
                       "Content-Length": String(data.count)]
        if let csp, name.hasSuffix(".html") { headers["Content-Security-Policy"] = csp }
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

@MainActor
final class Delegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    var finished = false
    var navigations: [String] = []
    var opens: [String] = []
    var captureRequests = 0

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { print("didFail \(error)") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { print("didFailProvisional \(error)") }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url?.absoluteString ?? "?"
        let main = action.targetFrame?.isMainFrame ?? true
        navigations.append("\(main ? "main" : "sub") \(url)")
        if url.hasPrefix("dgw://") || url.hasPrefix("about:") { return .allow }
        // In the probe the delegate lets sub-frames through, so that the rule list and the header
        // are the only things between an iframe and the server.
        return main ? .cancel : .allow
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        opens.append(action.request.url?.absoluteString ?? "?")
        return nil
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        captureRequests += 1
        return .deny
    }
}

func webKitHelpers() -> [(pid: pid_t, name: String, start: Double)] {
    var pids = [pid_t](repeating: 0, count: 4096)
    let bytes = proc_listallpids(&pids, Int32(MemoryLayout<pid_t>.size * pids.count))
    var found: [(pid_t, String, Double)] = []
    for pid in pids.prefix(Int(bytes)) where pid > 0 {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
        let text = String(cString: path)
        guard text.contains("com.apple.WebKit.") else { continue }
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, info.pbi_uid == getuid() else { continue }
        found.append((pid, (text as NSString).lastPathComponent, Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6))
    }
    return found
}

@MainActor
func run() async {
    let server = HitServer()
    server.start()
    let local = "http://127.0.0.1:\(server.port)"
    let base = foreign ? "http://stray.driftglass.invalid:8080" : local
    let socketBase = foreign ? "ws://stray.driftglass.invalid:8080" : "ws://127.0.0.1:\(server.port)"
    print("server at \(local); page asks for \(base); rules=\(useRules) csp=\(useCSP) proxy=\(useProxy)")

    let work = FileManager.default.temporaryDirectory.appendingPathComponent("dgw-probe-\(getpid())", isDirectory: true)
    let item = work.appendingPathComponent("item", isDirectory: true)
    try? FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
    let page = """
    <!doctype html><html><head><meta charset="utf-8"></head><body><canvas id="c"></canvas><script>
    var B = "\(base)";
    var R = { secure: window.isSecureContext, mediaDevices: typeof navigator.mediaDevices, geolocation: typeof navigator.geolocation,
              visibility: document.visibilityState, raf: 0, timers: 0, routes: {}, csp: [], storage: null, origin: location.origin,
              webgl: null, serviceWorker: typeof navigator.serviceWorker, notification: typeof Notification };
    window.R = R;
    document.addEventListener('securitypolicyviolation', function (e) { R.csp.push(e.effectiveDirective + ' ' + e.blockedURI); });
    function tick() { R.raf++; requestAnimationFrame(tick); } requestAnimationFrame(tick);
    setInterval(function () { R.timers++; }, 10);
    try { localStorage.setItem('k', 'v'); R.storage = localStorage.getItem('k'); } catch (e) { R.storage = 'error ' + e; }
    try { R.webgl = !!document.getElementById('c').getContext('webgl'); } catch (e) { R.webgl = 'error ' + e; }
    fetch(B + '/fetch').then(function () { R.routes.fetch = 'loaded'; }, function (e) { R.routes.fetch = 'failed'; });
    fetch('data.json').then(function (r) { return r.text(); }).then(function (t) { R.routes.localFetch = t; }, function (e) { R.routes.localFetch = 'failed ' + e; });
    fetch('file:///etc/hosts').then(function () { R.routes.fileFetch = 'loaded'; }, function (e) { R.routes.fileFetch = 'failed'; });
    var i = new Image(); i.onload = function () { R.routes.img = 'loaded'; }; i.onerror = function () { R.routes.img = 'failed'; }; i.src = B + '/img';
    try { var w = new WebSocket('\(socketBase)/ws'); w.onerror = function () { R.routes.ws = 'error'; }; w.onopen = function () { R.routes.ws = 'open'; }; }
    catch (e) { R.routes.ws = 'threw ' + e.name; }
    var f = document.createElement('iframe'); f.src = B + '/iframe'; f.onload = function () { R.routes.iframe = 'load event'; }; document.body.appendChild(f);
    try { var o = window.open(B + '/open'); R.routes.open = o ? 'window' : 'null'; } catch (e) { R.routes.open = 'threw ' + e.name; }
    try { R.routes.beacon = navigator.sendBeacon(B + '/beacon', 'x'); } catch (e) { R.routes.beacon = 'threw ' + e.name; }
    setTimeout(function () { var a = document.createElement('a'); a.href = B + '/anchor'; document.body.appendChild(a); a.click(); R.routes.anchor = 'clicked'; }, 1500);
    </script></body></html>
    """
    try? Data(page.utf8).write(to: item.appendingPathComponent("index.html"))
    try? Data("{\"local\":true}".utf8).write(to: item.appendingPathComponent("data.json"))

    let before = Set(webKitHelpers().map(\.pid))
    let created = Date().timeIntervalSince1970
    let configuration = WKWebViewConfiguration()
    let identifier = UUID()
    configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: identifier)
    let csp = "default-src 'self' dgw: data: blob: 'unsafe-inline' 'unsafe-eval'"
    let handler = ItemHandler(folder: item, csp: useCSP ? csp : nil)
    if useProxy {
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: server.port) ?? .any)
        configuration.websiteDataStore.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: endpoint)]
        print("proxy configuration set on the data store: \(configuration.websiteDataStore.proxyConfigurations.count)")
    }
    configuration.setURLSchemeHandler(handler, forURLScheme: "dgw")
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    configuration.mediaTypesRequiringUserActionForPlayback = .audio
    if useRules {
        let rules = """
        [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
        """
        let store = WKContentRuleListStore(url: work.appendingPathComponent("rules", isDirectory: true))!
        do {
            if let list = try await store.compileContentRuleList(forIdentifier: "block-network", encodedContentRuleList: rules) {
                configuration.userContentController.add(list)
                print("rule list compiled")
            }
        } catch { print("rule list failed: \(error)") }
    }
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1470, height: 956), configuration: configuration)
    let delegate = Delegate()
    view.navigationDelegate = delegate
    view.uiDelegate = delegate
    view.load(URLRequest(url: URL(string: "dgw://item-abc/index.html")!))
    for _ in 0..<100 where !delegate.finished { try? await Task.sleep(nanoseconds: 100_000_000) }
    print("finished load: \(delegate.finished)")
    try? await Task.sleep(nanoseconds: 3_000_000_000)

    func evaluate(_ script: String) async -> String {
        await withCheckedContinuation { continuation in
            view.evaluateJavaScript(script) { value, error in
                continuation.resume(returning: error.map { "error: \($0.localizedDescription)" } ?? String(describing: value ?? "nil"))
            }
        }
    }
    print("page: " + (await evaluate("JSON.stringify(window.R)")))
    let first = await evaluate("[R.raf, R.timers].join(',')")
    try? await Task.sleep(nanoseconds: 2_000_000_000)
    print("raf,timers over 2 s without a window: \(first) -> \(await evaluate("[R.raf, R.timers].join(',')"))")
    print("media capture: " + (await evaluate("typeof navigator.mediaDevices")))
    // An isolated world sees the same DOM events but the page cannot reach its variables.
    let world = WKContentWorld.world(name: "driftglass")
    let isolated: String = await withCheckedContinuation { continuation in
        view.evaluateJavaScript("typeof window.R + ' ' + document.visibilityState", in: nil, in: world) { result in
            switch result {
            case .success(let value): continuation.resume(returning: "\(value)")
            case .failure(let error): continuation.resume(returning: "error \(error.localizedDescription)")
            }
        }
    }
    print("isolated world sees page variable R as: \(isolated)")
    // Top-level navigation away from the item.
    _ = await evaluate("location.href = '\(base)/toplevel'; 1")
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    print("url after top-level navigation attempt: \(view.url?.absoluteString ?? "nil")")
    print("navigation decisions: \(delegate.navigations)")
    print("window.open requests seen by the delegate: \(delegate.opens)")
    print("served by the scheme handler: \(handler.served)")
    print("SERVER HITS: \(server.snapshot())")

    let after = webKitHelpers().filter { !before.contains($0.pid) }
    for helper in after {
        let app = NSRunningApplication(processIdentifier: helper.pid)
        print("new helper pid \(helper.pid) \(helper.name) started \(String(format: "%.2f", helper.start - created)) s after the view; LS name: \(app?.localizedName ?? "none")")
    }
    let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
    for candidate in ["WebKit/web-probe", "Caches/web-probe", "HTTPStorages/web-probe"] {
        let path = library.appendingPathComponent(candidate).path
        print("\(candidate): \(FileManager.default.fileExists(atPath: path) ? "exists" : "absent")")
    }

    // Leave nothing behind: the view first, then its data store.
    view.navigationDelegate = nil
    view.uiDelegate = nil
    view.stopLoading()
    view.removeFromSuperview()
    try? await Task.sleep(nanoseconds: 300_000_000)
    do {
        try await WKWebsiteDataStore.remove(forIdentifier: identifier)
        print("data store removed")
    } catch { print("data store not removed: \(error.localizedDescription)") }
    try? FileManager.default.removeItem(at: work)
    exit(0)
}

Task { @MainActor in await run() }
RunLoop.main.run()
