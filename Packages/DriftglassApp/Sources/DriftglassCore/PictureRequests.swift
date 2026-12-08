import Foundation

/// The bookkeeping of the pictures a grid asks for over the network (the thumbnails and previews
/// of the tab «Мастерская»): who waits for which picture, which request is under way, which one
/// failed. The catalogue starts picture requests one a second in the order they were asked, so a
/// request nobody waits for any more must leave that queue: otherwise the pictures of the page
/// he looks at wait behind those of the pages he left (rule 6 of increment 11: only what he is
/// looking at is fetched).
///
/// - A request belongs to its owners (a cell, the details panel). `release(owner:)` takes an
///   owner out of everything it waits for; a request without owners is cancelled.
/// - `keepOnly` cancels every request whose key is not among those of the page that shows now.
/// - A cancelled request is not a failed one: it is asked again the next time it is wanted.
/// - A picture that could not be had is not asked again until `forgetFailures()`.
///
/// `Value` is what the loader makes (a decoded picture). The class holds no pictures itself.
@MainActor
public final class PictureRequests<Value> {
    /// What a loader hands back across the actor boundary.
    public struct Loaded: @unchecked Sendable {
        public var value: Value?
        public init(_ value: Value?) { self.value = value }
    }

    /// Loads one picture. It throws `CancellationError` when its task was cancelled; nil is "could
    /// not be had".
    public typealias Loader = @Sendable () async throws -> Loaded

    public enum Answer: Equatable, Sendable {
        /// The request was started, or one for the same key runs already and this owner waits for it too.
        case waiting
        /// It failed before and is not asked again until `forgetFailures()`.
        case failedEarlier
    }

    private struct Waiter {
        var owner: AnyHashable
        var completion: @MainActor (Value?) -> Void
    }

    private var tasks: [String: Task<Void, Never>] = [:]
    private var waiters: [String: [Waiter]] = [:]
    /// Tells a request that was cancelled and started again from its first run.
    private var generation: [String: Int] = [:]
    private var failed = Set<String>()
    /// Called with the value of every request that ended with one, before the waiters hear it
    /// (the store keeps the picture).
    public var onLoaded: (@MainActor (_ key: String, _ value: Value) -> Void)?

    public init() {}

    /// The keys of the requests that are under way.
    public var pendingKeys: Set<String> { Set(tasks.keys) }
    public var pendingCount: Int { tasks.count }
    public var failedKeys: Set<String> { failed }
    /// How many requests were started, and how many of them were cancelled before they ended.
    public private(set) var startedCount = 0
    public private(set) var cancelledCount = 0

    /// Asks for the picture `key`. `completion` is called once when it has arrived (nil: it could
    /// not be had); it is never called for a request that was cancelled or that this owner let go of.
    @discardableResult
    public func ask(_ key: String, owner: AnyHashable, load: @escaping Loader, completion: @escaping @MainActor (Value?) -> Void) -> Answer {
        if failed.contains(key) { return .failedEarlier }
        waiters[key, default: []].append(Waiter(owner: owner, completion: completion))
        guard tasks[key] == nil else { return .waiting }
        startedCount += 1
        let run = (generation[key] ?? 0) + 1
        generation[key] = run
        tasks[key] = Task.detached(priority: .utility) { [weak self] in
            var loaded: Loaded?
            var cancelled = false
            do {
                loaded = try await load()
            } catch is CancellationError {
                cancelled = true
            } catch {
                loaded = Loaded(nil)
            }
            if Task.isCancelled { cancelled = true }
            let result = cancelled ? nil : loaded
            await self?.finish(key: key, run: run, loaded: result)
        }
        return .waiting
    }

    private func finish(key: String, run: Int, loaded: Loaded?) {
        // A request that was cancelled (and perhaps started again since) decides nothing.
        guard generation[key] == run, tasks[key] != nil else { return }
        tasks[key] = nil
        let waiting = waiters.removeValue(forKey: key) ?? []
        guard let loaded else { return }
        if let value = loaded.value {
            onLoaded?(key, value)
        } else {
            failed.insert(key)
        }
        for waiter in waiting { waiter.completion(loaded.value) }
    }

    private func cancel(_ key: String) {
        guard let task = tasks.removeValue(forKey: key) else { return }
        waiters[key] = nil
        cancelledCount += 1
        task.cancel()
    }

    /// The owner no longer waits for anything (its cell shows another tile now). Requests nobody
    /// else waits for are cancelled.
    public func release(owner: AnyHashable) {
        for (key, list) in waiters {
            let rest = list.filter { $0.owner != owner }
            guard rest.count != list.count else { continue }
            if rest.isEmpty {
                cancel(key)
            } else {
                waiters[key] = rest
            }
        }
    }

    /// Another page shows: every request whose key is not among `keys` is cancelled, except
    /// what `owner` waits for (the details panel keeps the picture of the file that is selected).
    public func keepOnly(_ keys: Set<String>, andOf owner: AnyHashable? = nil) {
        for key in tasks.keys where !keys.contains(key) {
            if let owner, waiters[key]?.contains(where: { $0.owner == owner }) == true { continue }
            cancel(key)
        }
    }

    /// True while a request for this key is under way.
    public func isPending(_ key: String) -> Bool { tasks[key] != nil }

    /// What failed is asked for again the next time it is wanted.
    public func forgetFailures() { failed.removeAll() }
}
