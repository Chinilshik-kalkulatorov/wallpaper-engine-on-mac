import Foundation

/// A cache with a strict bound on what it holds. Every entry has a cost (for a picture: its bytes
/// in memory); when the costs add up to more than `costLimit`, or there are more than
/// `countLimit` entries, the ones that were used longest ago go until both bounds hold again.
///
/// The preview pictures of the grid are kept in one of these: a library of several hundred
/// wallpapers scrolled to its end must not keep every picture it has shown on a Mac with 8 GB.
public struct BoundedCache<Key: Hashable, Value> {
    public let costLimit: Int
    public let countLimit: Int
    /// The costs of everything held, added up. Never above `costLimit`.
    public private(set) var totalCost = 0
    private var entries: [Key: (value: Value, cost: Int, used: UInt64)] = [:]
    private var clock: UInt64 = 0

    public init(costLimit: Int, countLimit: Int) {
        self.costLimit = max(0, costLimit)
        self.countLimit = max(0, countLimit)
    }

    public var count: Int { entries.count }

    public func contains(_ key: Key) -> Bool { entries[key] != nil }

    /// The value, which counts as used now.
    public mutating func value(for key: Key) -> Value? {
        guard var entry = entries[key] else { return nil }
        clock += 1
        entry.used = clock
        entries[key] = entry
        return entry.value
    }

    /// Keeps the value and lets the ones used longest ago go until the bounds hold. A value that
    /// costs more than the whole limit is not kept; false then.
    @discardableResult
    public mutating func insert(_ value: Value, for key: Key, cost: Int) -> Bool {
        let cost = max(0, cost)
        if let old = entries.removeValue(forKey: key) { totalCost -= old.cost }
        guard cost <= costLimit, countLimit > 0 else { return false }
        clock += 1
        entries[key] = (value, cost, clock)
        totalCost += cost
        while totalCost > costLimit || entries.count > countLimit {
            guard let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key, let gone = entries.removeValue(forKey: oldest) else { break }
            totalCost -= gone.cost
        }
        return true
    }

    public mutating func removeAll() {
        entries.removeAll()
        totalCost = 0
    }
}
