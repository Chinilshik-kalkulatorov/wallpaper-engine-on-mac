import Foundation

/// What happened to one Steam download in one pass of the importer.
public struct SteamImportEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case imported, replaced
        /// Already in the library and the same.
        case unchanged
        /// Not complete yet, or seen changing; it is looked at again in the next pass.
        case waiting
        /// The owner removed it from the library earlier; it is imported again only when asked for by id.
        case skipped
        case failed
    }

    public var kind: Kind
    public var path: String
    public var workshopID: String?
    public var isBase: Bool
    public var detail: String
    public var result: ImportResult?
    /// Set for a failure that was a refusal for lack of space.
    public var missingBytes: Int64?
    /// For `waiting`: why, one entry for each reason that `detail` joins (`SteamWaitReason`).
    public var waitReasons: [SteamWaitReason]?
    /// For a Workshop item the client lists: the manifest of the files this event is about
    /// (schema 7), and the manifest of the copy the library held before, when it knew one. Both
    /// set and different on a `replaced` event: the client updated the item.
    public var installedManifest: String? = nil
    public var previousManifest: String? = nil
}

/// Imports what Steam has downloaded. One `pass` looks at the Steam folders once; the watch mode
/// is a pass every few seconds that imports a download only when it is complete and looked the
/// same in two passes in a row.
public struct SteamImporter: Sendable {
    public let store: LibraryStore
    public let bridge: SteamBridge
    public var importOptions: ImportOptions
    /// Holds the client's newer copies even while «Обновлять автоматически» is on. Every pass
    /// reads the library's setting itself (`LibraryStore.automaticUpdates()`), so every importer
    /// (the CLI's `steam import` and `steam watch`, the window's look, `ClientWorkshopSession`)
    /// obeys it: while it is off, or while this is true, a newer copy of an item the client
    /// holds is not taken unless its id or folder is named (`ClientWorkshopSession.applyUpdate`);
    /// the pass reports it as `skipped`. Setting this false does not override the setting.
    public var holdClientUpdates = false
    private var previousDigests: [String: String] = [:]
    private var lastWaitingDetail: [String: String] = [:]
    private var lastAdopted: [String: String] = [:]

    public init(store: LibraryStore, bridge: SteamBridge, importOptions: ImportOptions = ImportOptions()) {
        self.store = store
        self.bridge = bridge
        self.importOptions = importOptions
    }

    /// - Parameters:
    ///   - requireStable: Import only what had the same contents in the previous pass (watch mode).
    ///   - onlyIDs: Restrict the pass to these Workshop ids; nil for everything.
    ///   - onlyPaths: Restrict the pass to the downloads in these folders (the base depot too,
    ///     whatever `includeBase` says); nil for everything. A folder that is named counts as
    ///     asked for, like an id: a copy the owner removed, or imported by hand, is replaced.
    ///   - includeBase: Whether the base installation is part of the pass.
    ///   - includeRemoved: Import again what the owner removed from the library.
    ///   - repeatWaiting: Report a waiting download in every pass, not only when its reason changes.
    public mutating func pass(requireStable: Bool, onlyIDs: Set<String>? = nil, onlyPaths: Set<String>? = nil, includeBase: Bool = true,
                              includeRemoved: Bool = false, repeatWaiting: Bool = true) -> (scan: SteamScan, events: [SteamImportEvent]) {
        // «Обновлять автоматически» is read at every pass; a setting that cannot be read counts
        // as its default (on).
        let holdUpdates = holdClientUpdates || !((try? store.automaticUpdates()) ?? true)
        let wantedPaths = onlyPaths.map { Set($0.map { PathTools.comparisonKey(PathTools.canonical($0)) }) }
        var scan = bridge.scan()
        try? store.annotate(&scan)
        var events: [SteamImportEvent] = []
        // The base first: scenes imported after it are scanned with the shared assets.
        let ordered = scan.downloads.filter { $0.kind == .baseDepot } + scan.downloads.filter { $0.kind != .baseDepot }
        var digests: [String: String] = [:]
        for download in ordered {
            let path = download.location.path
            digests[path] = download.sourceDigest
            let isBase = download.kind == .baseDepot
            let namedByPath = wantedPaths?.contains(PathTools.comparisonKey(path)) ?? false
            if wantedPaths != nil {
                guard namedByPath else { continue }
            } else {
                if isBase, !includeBase { continue }
                if let onlyIDs, !isBase {
                    guard let id = download.workshopID, onlyIDs.contains(id) else { continue }
                }
            }
            // What the library holds of this item now (before anything of this pass).
            let held = download.workshopID.flatMap { try? store.item(key: $0) }
            let clientManifest = download.kind == .workshopItem ? download.installedManifest : nil
            func event(_ kind: SteamImportEvent.Kind, _ detail: String, result: ImportResult? = nil, missing: Int64? = nil) -> SteamImportEvent {
                SteamImportEvent(kind: kind, path: path, workshopID: download.workshopID, isBase: isBase, detail: detail, result: result, missingBytes: missing,
                                 installedManifest: clientManifest, previousManifest: clientManifest == nil ? nil : held?.installedManifest)
            }
            func waiting(_ detail: String, _ reasons: [SteamWaitReason]) {
                if repeatWaiting || lastWaitingDetail[path] != detail {
                    var waits = event(.waiting, detail)
                    waits.waitReasons = reasons
                    events.append(waits)
                }
                lastWaitingDetail[path] = detail
            }
            let state = download.libraryState ?? .new
            let named = namedByPath || (onlyIDs?.contains(download.workshopID ?? "") ?? false)
            if state == .imported {
                // A base taken without an end signal is confirmed once Steam logs the end.
                if isBase, download.endSignal, (try? store.baseProvisional()) != nil {
                    try? store.setBaseProvisional(nil)
                    events.append(event(.unchanged, "already in the library; Steam has now logged the end of the download, no longer provisional"))
                    continue
                }
                // The same files; the manifest the client names for them is noted when it is news.
                if let clientManifest, held?.installedManifest != clientManifest { try? store.noteInstalledManifest(of: download) }
                if repeatWaiting { events.append(event(.unchanged, "already in the library")) }
                continue
            }
            // His own confirmed «Отписаться»: the client has not dropped the item yet, and what
            // it still holds is not taken again.
            if !named, !isBase, let id = download.workshopID, (try? store.subscriptionState(workshopID: id)) == .pendingUnsubscribe {
                if repeatWaiting { events.append(event(.skipped, "being unsubscribed; waiting for the Steam client to drop it")) }
                continue
            }
            if state == .removed, !includeRemoved, !named {
                if repeatWaiting { events.append(event(.skipped, "removed from the library earlier; name its id to import it again")) }
                continue
            }
            // A copy the owner imported by hand from a folder outside Steam (an edited or a
            // SteamCMD copy) is not replaced by Steam's copy unless he asks for it.
            // The client is the authority for an item it lists (amendment of 2026-12-02). A copy
            // without a known manifest takes the client's as its baseline when both hold the same
            // files (nothing is copied); otherwise, and whenever the client's manifest differs
            // from the copy's, the client's files are imported beside the old copy and swapped in.
            var clientUpdate = false
            if state == .changed, !isBase, let clientManifest, let held, held.filesPresent, held.origin == .workshop {
                if held.installedManifest == nil, download.isComplete, (try? store.adoptClientCopy(download, gate: bridge.gate)) == true {
                    lastWaitingDetail[path] = nil
                    let detail = "the Steam client's copy holds the same files; its manifest \(clientManifest) is now the baseline, nothing was copied"
                    if repeatWaiting || lastAdopted[path] != clientManifest { events.append(event(.unchanged, detail)) }
                    lastAdopted[path] = clientManifest
                    continue
                }
                // Without a baseline nothing says whether the client's different files are an
                // update or the copy here is the owner's own: the client's count as the update
                // only when they are newer than the import of the copy.
                clientUpdate = held.installedManifest != clientManifest
                    && (held.installedManifest != nil || download.newestChange > Double(held.importedAt ?? 0))
            }
            if clientUpdate, holdUpdates, !named {
                let detail = "the Steam client has a newer version (\(clientManifest ?? "?")); «Обновлять автоматически» is off, so the copy here stays until «Обновить»"
                if repeatWaiting || lastWaitingDetail[path] != detail { events.append(event(.skipped, detail)) }
                lastWaitingDetail[path] = detail
                continue
            }
            if state == .changed, !isBase, !importOptions.force, !named, !clientUpdate, let id = download.workshopID,
               let held, held.filesPresent, let source = held.sourcePath,
               bridge.gate.classify(URL(fileURLWithPath: source)) == .outside {
                let detail = "the library's copy was imported by hand from \(source); name its id (steam import \(id)) or use --force to replace it with Steam's copy"
                if repeatWaiting || lastWaitingDetail[path] != detail { events.append(event(.skipped, detail)) }
                lastWaitingDetail[path] = detail
                continue
            }
            guard download.isComplete else {
                waiting(download.reasons.joined(separator: "; "), download.waitReasons)
                continue
            }
            if requireStable, previousDigests[path] != download.sourceDigest {
                let first = "seen in this state for the first time; it is imported when the next look finds it unchanged"
                waiting(first, [SteamWaitReason(.firstSeen, first)])
                continue
            }
            do {
                let result = try store.importDownload(download, gate: bridge.gate, options: importOptions)
                lastWaitingDetail[path] = nil
                var provisional = ""
                var confirmedNow = false
                if isBase {
                    if download.endSignal {
                        // The same files, and Steam has now logged the end: no longer provisional.
                        if result.action == .unchanged, (try? store.baseProvisional()) != nil { confirmedNow = true }
                        try store.setBaseProvisional(nil)
                    } else if result.action != .unchanged {
                        try store.setBaseProvisional("taken from \(path) after \(Int(bridge.now().timeIntervalSince1970 - download.newestChange) / 60) min without changes; Steam logged no end of the download. If Steam changes the files later, the next steam import or watch replaces this copy")
                        provisional = "; provisional (no end of the download was logged)"
                    }
                }
                switch result.action {
                case .imported: events.append(event(.imported, "\(result.fileCount) files, \(ByteCount.text(result.sizeBytes))\(provisional)", result: result))
                case .replaced: events.append(event(.replaced, "\(result.fileCount) files, \(ByteCount.text(result.sizeBytes))\(provisional)", result: result))
                case .unchanged:
                    if confirmedNow {
                        events.append(event(.unchanged, "already in the library; Steam has now logged the end of the download, no longer provisional", result: result))
                    } else if repeatWaiting {
                        events.append(event(.unchanged, "already in the library", result: result))
                    }
                }
            } catch let error as LibraryError {
                if case .sourceChanged = error {
                    waiting("\(error)", [SteamWaitReason(.changedWhileCopying, "\(error)")])
                } else {
                    events.append(event(.failed, "\(error)", missing: error.missingBytes))
                }
            } catch {
                events.append(event(.failed, "\(error)"))
            }
        }
        previousDigests = digests
        return (scan, events)
    }
}
