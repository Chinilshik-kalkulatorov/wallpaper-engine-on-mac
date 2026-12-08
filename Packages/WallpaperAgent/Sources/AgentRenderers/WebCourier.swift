import Foundation
import WebKit

/// How the agent reaches a running web wallpaper without handing it a user gesture.
///
/// `WKWebView.evaluateJavaScript` runs its script as if the user had just clicked: every function
/// of the page that runs inside it (a listener of a dispatched event, the page's property
/// listener, a getter the page put in the way) is "processing a user gesture", and WebKit then
/// lets it do what it reserves for a real click: start media with sound in a page that is
/// muted, write the clipboard, ask for a share sheet (measured with
/// `Experiments/web-activation-probe.swift`, NOTES.md "W3"). WebKit has no public switch for
/// that. So nothing is evaluated in a wallpaper's page at all. Instead:
///
/// - a user script in the script world the page cannot reach (`WebScripts.courier`) asks this
///   object for work with `postMessage` and gets the answer when there is some (the reply to a
///   script message is a promise that resolves like any other, without a gesture);
/// - it carries the work out there (dispatching pointer events, reading its own counters), or
///   hands it to a function in the page's own world over a `MessagePort` the two scripts
///   exchanged before any script of the page ran (calling the page's listener, reading and
///   setting what the playback script holds);
/// - the answer comes back as another message.
///
/// The work is a fixed list of named operations with JSON values as arguments
/// (`WebScripts.Operation`), never script text. The message handler exists in that one script
/// world only: the page itself still has none and cannot call native code.
@MainActor
final class WebCourier: NSObject, WKScriptMessageHandlerWithReply {
    /// The name of the message handler (`webkit.messageHandlers.<name>` in the monitor world).
    nonisolated static let handlerName = "driftglassCourier"
    /// Work that waits for a page that does not ask for any (it hangs): more than this is refused.
    nonisolated static let queueLimit = 256

    enum Outcome: Sendable {
        /// What the operation returned.
        case value(String)
        /// The operation threw, or its document went away before it answered.
        case failed(String)
        /// The courier was closed, or the queue is full.
        case dropped
    }

    private struct Command {
        let id: Int
        let operation: WebScripts.Operation
        var completion: (@MainActor (Outcome) -> Void)?
    }

    private let world: WKContentWorld
    /// Called after work was handed to the page. The work travels as the reply to a message of
    /// the page, and WebKit does not wake a web content process for a reply: the process of a
    /// page that is not visible is suspended after a few idle seconds, and the reply then waits
    /// until something else wakes it (measured, NOTES.md "W3"). The renderer makes a request
    /// of its own to the page's process here, which does wake it.
    var wake: (@MainActor () -> Void)?
    /// Not handed to the page yet.
    private var queue: [Command] = []
    /// Handed to the page, answer outstanding.
    private var sent: [Int: @MainActor (Outcome) -> Void] = [:]
    /// The page's waiting request for work.
    private var poll: (@MainActor @Sendable (Any?, String?) -> Void)?
    /// Which document is asking (each run of the courier script names itself), and the names
    /// before it: a document that was replaced can still ask once more, and must not take the
    /// work of the one that replaced it.
    private var instance: String?
    private var retired: [String] = []
    /// What a run of the courier script is answered that is no longer the newest: it ends.
    nonisolated static let retiredAnswer = "retired"
    private var nextID = 0
    private var closed = false
    /// For the status and the tests: requests for work received, and messages that were refused.
    private(set) var polls = 0
    private(set) var refusedMessages = 0

    init(world: WKContentWorld) {
        self.world = world
    }

    /// Queues an operation for the page. `completion` is called once: with what the operation
    /// returned, with its failure, or with `.dropped`. An operation with a `replaces` key takes
    /// the place of one with the same key that still waits at the end of the queue (the newest
    /// pointer position is the only one that matters). Returns the number to `forget` it by.
    @discardableResult
    func send(_ operation: WebScripts.Operation, completion: (@MainActor (Outcome) -> Void)? = nil) -> Int {
        nextID += 1
        let id = nextID
        guard !closed else {
            completion?(.dropped)
            return id
        }
        if let key = operation.replaces, let last = queue.last, last.operation.replaces == key, last.completion == nil, completion == nil {
            queue[queue.count - 1] = Command(id: id, operation: operation, completion: nil)
        } else {
            guard queue.count < Self.queueLimit else {
                completion?(.dropped)
                return id
            }
            queue.append(Command(id: id, operation: operation, completion: completion))
        }
        flush()
        return id
    }

    /// The caller no longer waits for this operation (its time limit passed): its completion is
    /// never called, and it is not handed to the page when it has not been yet.
    func forget(_ id: Int) {
        sent[id] = nil
        queue.removeAll { $0.id == id }
    }

    /// Ends everything: what waits is `.dropped`, and the page's request for work is answered
    /// with an error (its script then stops asking).
    func close() {
        guard !closed else { return }
        closed = true
        let waiting = queue.compactMap(\.completion) + Array(sent.values)
        queue = []
        sent = [:]
        if let poll {
            self.poll = nil
            poll(nil, "the wallpaper is gone")
        }
        for completion in waiting { completion(.dropped) }
    }

    /// Hands the queue to the page when it is waiting for work.
    private func flush() {
        guard let poll, !queue.isEmpty else { return }
        self.poll = nil
        let work = queue
        queue = []
        var list: [[String: Any]] = []
        for command in work {
            if let completion = command.completion { sent[command.id] = completion }
            var entry: [String: Any] = ["id": command.id, "world": command.operation.world.rawValue, "op": command.operation.name,
                                        "args": command.operation.arguments]
            if command.operation.quiet { entry["quiet"] = true }
            list.append(entry)
        }
        poll(list, nil)
        wake?()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        // Only the courier script: the main frame, in the world the handler was registered for.
        guard !closed, message.world.name == world.name, message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let kind = body["kind"] as? String else {
            refusedMessages += 1
            replyHandler(nil, "refused")
            return
        }
        switch kind {
        case "poll":
            polls += 1
            guard let asking = body["instance"] as? String, !retired.contains(asking) else {
                replyHandler(Self.retiredAnswer, nil)
                return
            }
            if asking != instance {
                // Another document: what the one before it was handed and did not answer is lost.
                if let instance {
                    retired.append(instance)
                    if retired.count > 32 { retired.removeFirst() }
                }
                instance = asking
                let lost = sent
                sent = [:]
                for completion in lost.values { completion(.failed("the page was loaded again before it answered")) }
            }
            // A request that still waits belongs to a run that is over.
            if let stale = poll {
                poll = nil
                stale(Self.retiredAnswer, nil)
            }
            poll = replyHandler
            flush()
        case "done":
            replyHandler(nil, nil)
            guard let id = (body["id"] as? NSNumber)?.intValue, let completion = sent.removeValue(forKey: id) else { return }
            if let value = body["value"] as? String {
                completion(.value(value))
            } else {
                completion(.failed((body["error"] as? String) ?? "the page gave no answer"))
            }
        case "event":
            replyHandler(nil, nil)
            // A fixed list of names; the page can send this too, and gains nothing by it.
            guard let name = body["name"] as? String, Self.events.contains(name) else {
                refusedMessages += 1
                return
            }
            onEvent?(name)
        default:
            refusedMessages += 1
            replyHandler(nil, "refused")
        }
    }

    /// What the page's side may tell without being asked: that it registered an audio listener.
    nonisolated static let events: Set<String> = ["audio-listener"]
    /// Called with the name of such an event.
    var onEvent: (@MainActor (String) -> Void)?
}
