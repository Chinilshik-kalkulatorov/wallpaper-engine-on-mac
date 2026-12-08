// Experiment W3 (2026-11-28): which ways of reaching a page from the application hand the page a
// user gesture ("user activation"), and which do not. Not part of the package build. No window is
// created, nothing is put on screen, and the only sound a page of this probe may start is a
// 0.2 s clip of digital silence.
//
//   tools/with-build-lock.sh swiftc -swift-version 5 Packages/WallpaperAgent/Experiments/web-activation-probe.swift -o <scratch>/web-activation-probe
//   <scratch>/web-activation-probe        (about 45 s; the results are in NOTES.md, "W3")
//
// The page records, in every handler the application can make run, `navigator.userActivation`
// (time based) and whether `audio.play()` of a clip with a sound track is allowed while the web
// view requires a user action for audio (the gate WebKit ties to the gesture that is being
// processed at that moment). The probe then reaches the page in this order:
//
//   1. a `mousemove` dispatched from the reply to a script message (`postMessage` of a
//      `WKScriptMessageHandlerWithReply` in a script world of its own, answered later);
//   2. a call of the page's property listener, sent from that world to a function of the page's
//      own world over a `MessagePort` that was handed over when the document started;
//   3. only then the first `evaluateJavaScript`: a read of what the page recorded;
//   4. the page's own timer between two reads (did a mere read leave the page activated?);
//   5. a `mousemove` dispatched with `evaluateJavaScript`;
//   6. work handed over as a reply after 8 idle seconds: does it arrive, and does a plain request
//      to the page's process (`requestMediaPlaybackState`) make it arrive.
import AppKit
import WebKit

setvbuf(stdout, nil, _IONBF, 0)

/// 0.2 s of silence, 8 kHz, 8 bit, one channel, as a data URL.
func silentClip() -> String {
    let samples = 1600
    var bytes = [UInt8]()
    func le32(_ value: Int) { for shift in [0, 8, 16, 24] { bytes.append(UInt8((value >> shift) & 0xff)) } }
    func le16(_ value: Int) { bytes.append(UInt8(value & 0xff)); bytes.append(UInt8((value >> 8) & 0xff)) }
    bytes += Array("RIFF".utf8); le32(36 + samples); bytes += Array("WAVEfmt ".utf8)
    le32(16); le16(1); le16(1); le32(8000); le32(8000); le16(1); le16(8)
    bytes += Array("data".utf8); le32(samples)
    bytes += [UInt8](repeating: 128, count: samples)
    return "data:audio/wav;base64," + Data(bytes).base64EncodedString()
}

let token = UUID().uuidString

let page = """
<!doctype html><html><body><div id="box" style="width:300px;height:300px"></div><script>
var log = [], samples = [];
function ua() {
  var a = navigator.userActivation;
  return a ? ((a.isActive ? 'ACTIVE' : 'inactive') + (a.hasBeenActive ? '+hasBeen' : '')) : 'no-userActivation';
}
function tryPlay(tag) {
  var clip = new Audio('\(silentClip())');
  clip.play().then(function () { log.push(tag + ': play allowed'); }, function (error) { log.push(tag + ': play refused (' + error.name + ')'); });
}
document.addEventListener('mousemove', function (event) { log.push('mousemove ' + event.clientX + ': ' + ua()); tryPlay('mousemove ' + event.clientX); });
window.wallpaperPropertyListener = { applyUserProperties: function (p) { log.push('listener ' + JSON.stringify(p) + ': ' + ua()); tryPlay('listener'); } };
setInterval(function () { samples.push(ua()); }, 250);
// A loop of port messages, which a view without a window does not slow down as it does timers:
// every change of `isActive` with its time, so that a short activation is not missed.
var changes = [], lastState = null, loop = new MessageChannel();
loop.port1.onmessage = function () {
  var state = ua();
  if (state !== lastState) { lastState = state; changes.push(Math.round(performance.now()) + ' ms ' + state); }
  loop.port2.postMessage(0);
};
loop.port2.postMessage(0);
</script></body></html>
"""

/// The page's own world: a function the other world can reach over a port, and nothing else.
let pageWorldScript = """
(function () {
  'use strict';
  var order = (window.__order = (window.__order || '') + 'P');
  function take(event) {
    event.stopImmediatePropagation();
    window.removeEventListener('dg-offer-\(token)', take, true);
    var port = event.ports[0];
    port.onmessage = function (message) {
      var listener = window.wallpaperPropertyListener;
      var called = false;
      if (listener && typeof listener.applyUserProperties === 'function') { listener.applyUserProperties(message.data); called = true; }
      port.postMessage({ called: called, order: order });
    };
  }
  window.addEventListener('dg-offer-\(token)', take, true);
  window.dispatchEvent(new Event('dg-ready-\(token)'));
})();
"""

/// The world the page cannot reach: asks the application for work and does it.
let monitorWorldScript = """
(function () {
  'use strict';
  var channel = new MessageChannel(), offered = false, relayed = null;
  function offer() {
    if (offered) { return; }
    var event = new MessageEvent('dg-offer-\(token)', { ports: [channel.port2] });
    offered = !window.dispatchEvent(event) || true;
  }
  window.addEventListener('dg-ready-\(token)', function () { offered = false; offer(); }, true);
  offer();
  channel.port1.onmessage = function (message) { relayed = message.data; };
  var post = window.webkit.messageHandlers.dg.postMessage.bind(window.webkit.messageHandlers.dg);
  function poll(report) {
    post(report).then(function (work) {
      if (work === 'move') {
        var target = document.elementFromPoint(40, 40) || document.documentElement;
        target.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: 40, clientY: 40, view: window }));
        poll('moved');
      } else if (work === 'listener') {
        channel.port1.postMessage({ colour: 'green' });
        setTimeout(function () { poll('relayed ' + JSON.stringify(relayed)); }, 1200);
      } else {
        poll('idle');
      }
    }, function (error) { /* the application went away */ });
  }
  poll('start');
})();
"""

@MainActor
final class Probe: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    var webView: WKWebView!
    var pending: ((Any?, String?) -> Void)?
    var reports: [String] = []
    var loaded = false

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        reports.append(String(describing: message.body))
        pending = replyHandler
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }

    func send(_ work: String) {
        guard let reply = pending else { print("  (no poll is waiting)"); return }
        pending = nil
        reply(work, nil)
    }

    func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func read(_ what: String, in world: WKContentWorld = .page) -> String {
        var answer: String?
        webView.evaluateJavaScript(what, in: nil, in: world) { result in
            switch result {
            case .success(let value): answer = String(describing: value)
            case .failure(let error): answer = "error: \(error.localizedDescription)"
            }
        }
        let deadline = Date().addingTimeInterval(5)
        while answer == nil, Date() < deadline { wait(0.02) }
        return answer ?? "(no answer)"
    }

    func run() {
        let monitor = WKContentWorld.world(name: "probe-monitor")
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        let scripts = configuration.userContentController
        scripts.addScriptMessageHandler(self, contentWorld: monitor, name: "dg")
        scripts.addUserScript(WKUserScript(source: pageWorldScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        scripts.addUserScript(WKUserScript(source: monitorWorldScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: monitor))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView.navigationDelegate = self
        webView.loadHTMLString(page, baseURL: URL(string: "https://probe.invalid/"))
        let deadline = Date().addingTimeInterval(10)
        while !loaded, Date() < deadline { wait(0.05) }
        print("loaded: \(loaded)")
        wait(1.5)

        print("1. mousemove from the reply to a script message")
        send("move")
        wait(1.5)
        print("2. the page's listener over the port between the worlds")
        send("listener")
        wait(2.5)
        print("   reports of the other world so far: \(reports)")

        print("3. first evaluateJavaScript (a read): what the page recorded until now")
        print("   log: " + read("JSON.stringify(log)"))
        print("   timer samples before the read: " + read("(function () { var s = samples; samples = []; return JSON.stringify(s); })()"))
        print("   message handler visible in the page's world: " + read("String(!!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dg))"))
        print("   order the two user scripts ran in (P is the page's world): " + read("String(window.__order)"))
        wait(3)
        print("4. timer samples between two reads (was the page left activated by a read?)")
        print("   " + read("(function () { var s = samples; samples = []; log = []; return JSON.stringify(s); })()"))
        wait(8)
        _ = read("(function () { samples = []; return ''; })()", in: monitor)
        wait(3)
        print("   after a read in the other world: " + read("(function () { var s = samples; samples = []; return JSON.stringify(s); })()"))

        print("   every change of the activation the page saw so far (its own clock): " + read("'now ' + Math.round(performance.now()) + ' ms; ' + JSON.stringify(changes)"))
        print("5. mousemove dispatched with evaluateJavaScript")
        _ = read("(function () { var t = document.elementFromPoint(60, 60) || document.documentElement; t.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: 60, clientY: 60, view: window })); return ''; })()", in: monitor)
        wait(1.5)
        print("   log: " + read("JSON.stringify(log)"))
        wait(4)
        print("   log 4 s later: " + read("JSON.stringify(log)"))
        print("   every change of the activation the page saw (its own clock): " + read("'now ' + Math.round(performance.now()) + ' ms; ' + JSON.stringify(changes)"))
        print("   reports of the other world: \(reports)")
        print("   page can post to the handler from its own world: " + read("(function () { try { window.webkit.messageHandlers.dg.postMessage('x'); return 'yes'; } catch (error) { return 'no (' + error.name + ')'; } })()"))

        print("6. work handed over as a reply after the page was left alone for 8 s (nothing evaluated meanwhile)")
        wait(8)
        let before = reports.count
        send("move")
        wait(2)
        print("   2 s after the reply: the page " + (reports.count > before ? "has carried it out" : "has NOT taken it (its process is suspended and a reply does not wake it)"))
        webView.requestMediaPlaybackState { _ in }
        wait(1)
        print("   1 s after a request to the page's process (requestMediaPlaybackState): the page "
            + (reports.count > before ? "has carried it out" : "has still not taken it"))
    }
}

MainActor.assumeIsolated {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let probe = Probe()
    probe.run()
}
exit(0)
