import Foundation

/// Which web content process belongs to which live web renderer of this process.
///
/// WebKit's public API does not say which process draws a `WKWebView`. A renderer therefore notes
/// the web content processes that exist before it makes its web view, loads its page, and takes the
/// one process of ours that appeared since and that no other live renderer has claimed. Renderers
/// pass this step one at a time (`enter`/`leave`), so two of them starting together cannot take
/// each other's process. A renderer that cannot tell its process apart claims none and is listed
/// as unknown.
///
/// The claim is what lets a renderer end its own process when WebKit does not: WebKit leaves a web
/// content process whose page hangs running after its web view is gone (measured, NOTES.md).
@MainActor
enum WebContentClaims {
    private static var claimed: [ObjectIdentifier: WebKitProcesses.Identity] = [:]
    private static var unknown: Set<ObjectIdentifier> = []
    private static var busy = false
    private static var waiters: [CheckedContinuation<Void, Never>] = []

    /// How long a process that keeps working after its renderer was torn down is watched before
    /// it is ended, and how much of one core it may use in the second half of that time.
    static let lingerCheck: TimeInterval = 2
    static let lingerCPUShare = 0.5
    /// How many measured spans of `lingerCheck` the watch takes at most before it leaves a
    /// process alone. One span was not enough under load: a full test run with a load average of
    /// 11 left a busy page's process running after teardown (review fixes of increment 9; the
    /// span's share was not recorded). A process that WebKit ends meanwhile ends the watch.
    static let lingerSpans = 5

    /// Waits until no other renderer is between its `enter` and `leave`.
    static func enter() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    static func leave() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    static func claim(_ owner: ObjectIdentifier, _ identity: WebKitProcesses.Identity?) {
        if let identity {
            claimed[owner] = identity
            unknown.remove(owner)
        } else {
            claimed[owner] = nil
            unknown.insert(owner)
        }
    }

    static func release(_ owner: ObjectIdentifier) {
        claimed[owner] = nil
        unknown.remove(owner)
    }

    static func isClaimed(_ identity: WebKitProcesses.Identity, byOtherThan owner: ObjectIdentifier? = nil) -> Bool {
        claimed.contains { $0.key != owner && $0.value == identity }
    }

    /// The process of a renderer that was torn down while its page seemed fine: WebKit normally
    /// ends it within moments. If it is still there after `lingerCheck` seconds and then uses more
    /// than `lingerCPUShare` of a core in one of the next `lingerSpans` spans of `lingerCheck`
    /// seconds, its page is busy and WebKit will not end it, so it is ended here. Not while another
    /// live renderer has claimed it, not while some live renderer does not know its process (it
    /// might share this one), and not in a span while a renderer is finding its own.
    static func endIfItKeepsWorking(_ identity: WebKitProcesses.Identity, log: (@Sendable (String) -> Void)?) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(lingerCheck * 1_000_000_000))
            guard var first = WebKitProcesses.cpuSeconds(of: identity) else { return }
            for _ in 0..<lingerSpans {
                try? await Task.sleep(nanoseconds: UInt64(lingerCheck * 1_000_000_000))
                guard let second = WebKitProcesses.cpuSeconds(of: identity) else { return }
                defer { first = second }
                guard second - first > lingerCPUShare * lingerCheck else { continue }
                guard !isClaimed(identity), unknown.isEmpty else {
                    log?("web content process \(identity.pid) keeps working after its page was closed, but it may be shared; left alone")
                    return
                }
                // Not while a renderer is finding its process (WebKit might give it this one):
                // the next span decides.
                if busy { continue }
                if WebKitProcesses.kill(identity) {
                    log?("ended web content process \(identity.pid): it kept working after its page was closed "
                        + "(\(String(format: "%.1f", second - first)) s of CPU in \(Int(lingerCheck)) s)")
                }
                return
            }
        }
    }
}
