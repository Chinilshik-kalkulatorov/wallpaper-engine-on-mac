import AgentCore
import Foundation
import WebKit

/// Keeps track of the persistent web data stores a run-time directory has created.
///
/// WebKit's public API does not let an application choose where a data store lives: a store made
/// with `WKWebsiteDataStore(forIdentifier:)` is kept under `~/Library/WebKit/<process name>/`,
/// outside the agent's run-time directory. The index is how the agent still knows which stores
/// are its own, so that they can be removed (`driftglass-agent --remove-web-data`).
@MainActor
public enum WebDataStores {
    private struct Index: Codable {
        var version = 1
        /// Item key to store identifier.
        var stores: [String: String] = [:]
    }

    private static func load(_ url: URL) -> Index {
        guard let data = try? Data(contentsOf: url), let index = try? JSONDecoder().decode(Index.self, from: data) else {
            return Index()
        }
        return index
    }

    private static func save(_ index: Index, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(index).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Round 3 of 1.0.0 (capability `reset-web-storage`): empties the store of an item that no
    /// page shows now: everything WebKit keeps in it (local storage, IndexedDB, caches, cookies).
    /// A store that was never made is not made for it. Returns whether there was one.
    public static func empty(_ identity: WebItemIdentity) async -> Bool {
        let existing: [UUID] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.fetchAllDataStoreIdentifiers { continuation.resume(returning: $0) }
        }
        guard existing.contains(identity.storeIdentifier) else { return false }
        let store = WKWebsiteDataStore(forIdentifier: identity.storeIdentifier)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        return true
    }

    /// Notes that the store of an item exists, before it is opened for the first time.
    public static func record(_ identity: WebItemIdentity, index url: URL) throws {
        var index = load(url)
        guard index.stores[identity.itemKey] != identity.storeIdentifier.uuidString else { return }
        index.stores[identity.itemKey] = identity.storeIdentifier.uuidString
        try save(index, to: url)
    }

    /// Why an index that exists cannot be read; nil when it reads or does not exist (no store was
    /// ever recorded). `load` takes an unreadable index for an empty one, which is right for
    /// recording but would let `--remove-web-data` report "0 of 0" over stores it cannot see.
    public static func indexProblem(index url: URL) -> String? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if (error as NSError).domain == NSCocoaErrorDomain, (error as NSError).code == NSFileReadNoSuchFileError { return nil }
            return "\(url.lastPathComponent): \(error.localizedDescription)"
        }
        do {
            _ = try JSONDecoder().decode(Index.self, from: data)
            return nil
        } catch {
            return "\(url.lastPathComponent) is not an index of web data stores"
        }
    }

    /// The identifiers the index lists, by item key.
    public static func recorded(index url: URL) -> [String: UUID] {
        load(url).stores.compactMapValues { UUID(uuidString: $0) }
    }

    /// The folders WebKit makes for a process that uses persistent stores, deepest first:
    /// `~/Library/WebKit/<process name>/WebsiteDataStore`, `~/Library/WebKit/<process name>`, and
    /// `$TMPDIR/<process name>/WebKit/ModelElement` with its two parents (measured: all of them stay,
    /// empty, after the stores are removed).
    public static func webKitFolders(processName: String, home: URL, temporary: URL) -> [URL] {
        let library = home.appendingPathComponent("Library/WebKit", isDirectory: true)
            .appendingPathComponent(processName, isDirectory: true)
        let scratch = temporary.appendingPathComponent(processName, isDirectory: true)
        return [library.appendingPathComponent("WebsiteDataStore", isDirectory: true), library,
                scratch.appendingPathComponent("WebKit/ModelElement", isDirectory: true),
                scratch.appendingPathComponent("WebKit", isDirectory: true), scratch]
    }

    /// Removes each folder that is empty, in the given order (`rmdir`: a folder with anything in
    /// it, for example the store of another run-time directory, is left alone). Returns the
    /// folders that were removed.
    @discardableResult
    public nonisolated static func removeEmptyFolders(_ folders: [URL]) -> [URL] {
        folders.filter { Darwin.rmdir($0.path) == 0 }
    }

    /// Removes every store the index lists and then the entries that are gone. A store that a web
    /// view still uses cannot be removed; it stays listed, with the reason in the result.
    public static func removeAll(index url: URL) async -> (removed: [String], failed: [String: String]) {
        // In a process that has not made any WebKit object yet (`--remove-web-data`), removing a
        // store crashed inside WebKit (measured: SIGSEGV in `RunLoop::dispatch` called from
        // `removeDataStoreWithIdentifierImpl`, after the first store). A data store object made
        // first sets WebKit up; a non-persistent one writes nothing to disk.
        let warmUp = WKWebsiteDataStore.nonPersistent()
        defer { withExtendedLifetime(warmUp) {} }
        var index = load(url)
        var removed: [String] = []
        var failed: [String: String] = [:]
        for (key, text) in index.stores.sorted(by: { $0.key < $1.key }) {
            guard let identifier = UUID(uuidString: text) else {
                index.stores[key] = nil
                continue
            }
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: identifier)
                index.stores[key] = nil
                removed.append(key)
            } catch {
                // A store that was recorded but never written does not exist for WebKit either.
                let existing: [UUID] = await withCheckedContinuation { continuation in
                    WKWebsiteDataStore.fetchAllDataStoreIdentifiers { continuation.resume(returning: $0) }
                }
                if existing.contains(identifier) {
                    failed[key] = error.localizedDescription
                } else {
                    index.stores[key] = nil
                    removed.append(key)
                }
            }
        }
        if index.stores.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? save(index, to: url)
        }
        return (removed, failed)
    }
}
