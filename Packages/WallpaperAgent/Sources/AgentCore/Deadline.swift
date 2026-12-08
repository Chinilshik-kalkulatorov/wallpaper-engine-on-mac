import Foundation

/// The time limits of the steps of one `set` request. Every step that waits for a file, a helper
/// program or the player has one, so a request always ends and the next one in the chain can run.
public enum TimeLimits {
    /// AVFoundation opening a file and reading its tracks (once for the file, once per remuxed copy).
    public static let probe: TimeInterval = 20
    /// All ffmpeg work of one request together (the copy with audio, without audio, and retagged).
    public static let remux: TimeInterval = 600
    /// Building the player for a display.
    public static let playerLoad: TimeInterval = 20
    /// The player becoming ready to play.
    public static let playerReady: TimeInterval = 15
    /// A web page finishing its load (its files come from the item folder, so this is generous).
    public static let webLoad: TimeInterval = 30
    /// A helper that does not end when asked (at its time limit, or when its request is withdrawn)
    /// is killed after this many seconds.
    public static let helperKillGrace: TimeInterval = 5
    /// Upper bound for a `set` on one display: three probes at most (the file, its copy, the
    /// retagged copy), the remux and the grace of its helper, the player, and the half second the
    /// window is given to settle.
    public static var setRequest: TimeInterval {
        3 * probe + remux + helperKillGrace + playerLoad + playerReady + 1
    }
}

public enum Deadline {
    private final class Once<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value?, Never>?

        init(_ continuation: CheckedContinuation<Value?, Never>) {
            self.continuation = continuation
        }

        func resume(_ value: Value?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
        }
    }

    /// Runs `operation` and returns its value, or nil when it has not finished after `seconds`.
    ///
    /// The caller is released at the deadline even if the operation never returns (a read from a
    /// named pipe or a stalled volume cannot be interrupted). The operation is cancelled then and
    /// left behind; whatever it still produces is dropped.
    public static func run<Value: Sendable>(seconds: TimeInterval,
                                            _ operation: @escaping @Sendable () async -> Value) async -> Value? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
            let once = Once(continuation)
            let work = Task { await operation() }
            let timer = Task {
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                once.resume(nil)
                work.cancel()
            }
            Task {
                let value = await work.value
                timer.cancel()
                once.resume(value)
            }
        }
    }
}
