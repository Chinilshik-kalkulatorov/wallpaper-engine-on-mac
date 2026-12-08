import AgentCore
import AgentRenderers
import AppKit

// Round 3 of 1.0.0 (capability `reset-web-storage`): «Сбросить» of a web wallpaper also empties
// the page's own web storage. With `set` the client adds `resetStorage`; for a wallpaper that does
// not show (or to empty it without a new `set`) there is `{"request":"reset-web-storage","path":…}`.

extension AgentController {
    func resetWebStorage(path: String) async -> Failure? {
        let item: ResolvedItem
        switch ItemResolver.resolve(path: path, libraryItems: paths.libraryItems) {
        case .success(let resolved): item = resolved
        case .failure(let error): return error.failure
        }
        guard item.kind == .web, let folder = item.folder else {
            return Failure(.unsupportedKind, "only a web wallpaper has web storage; \(path) is a \(item.kind.rawValue) wallpaper")
        }
        let identity = WebItemIdentity.derive(folder: folder, libraryItems: paths.libraryItems, runtimeDirectory: paths.directory)
        return await serialized(tickets: [:]) {
            let showing = self.sessions.values.sorted { $0.displayID < $1.displayID }.filter { session in
                guard let current = session.current, case .web(let shown) = current.content else { return false }
                return shown.storeIdentifier == identity.storeIdentifier
            }
            guard !showing.isEmpty else {
                let existed = await WebDataStores.empty(identity)
                self.log.write("web storage of \(identity.itemKey): " + (existed ? "emptied" : "there was none"))
                return nil
            }
            // A page that runs keeps what it holds in memory: it is made anew on an emptied store.
            var failures: [Failure] = []
            for session in showing {
                if let failure = await session.reloadClearingStorage() {
                    failures.append(showing.count > 1 ? failure.prefixed("display \(session.displayID): ") : failure)
                }
            }
            self.log.write("web storage of \(identity.itemKey): emptied, and the page loaded again on \(showing.count) display(s)")
            return Failure.joined(failures)
        }
    }
}
