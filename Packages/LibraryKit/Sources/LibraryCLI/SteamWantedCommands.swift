import Foundation
import LibraryKit

extension LibraryCLI {
    // MARK: steam

    static func steam(_ raw: [String], _ context: Context) async throws {
        guard let action = raw.first else { throw UsageError(message: "steam needs an action: scan, import, watch or client") }
        let rest = Array(raw.dropFirst())
        switch action {
        case "scan": try steamScan(rest, context)
        case "import": try steamImport(rest, context)
        case "watch": try await steamWatch(rest, context)
        case "client": try steamClient(rest, context)
        default: throw UsageError(message: "unknown steam action \(action)")
        }
    }

    static func downloadLabel(_ download: SteamDownload) -> String {
        switch download.kind {
        case .baseDepot: return download.isRowInstall ? "base installation (the installed row)" : "base installation"
        case .workshopItem: return "Workshop item \(download.workshopID ?? "?")"
        case .depotItem: return "item \(download.workshopID ?? "?") (depot download)"
        }
    }

    static func steamScan(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, values: ["--quiet-seconds", "--depot-quiet-seconds"])
        guard arguments.positional.isEmpty else { throw UsageError(message: "steam scan takes no arguments") }
        let bridge = try context.bridge(arguments)
        var scan = bridge.scan()
        let store = try context.openStore()
        try store.annotate(&scan)
        let out = context.output
        try out.emit(scan)
        out.say("Steam folder: \(scan.steamRoot) (\(scan.steamRootExists ? "found" : "not found"))")
        for root in scan.roots {
            var found: [String] = []
            if root.hasWorkshopContent { found.append("Workshop content") }
            if root.hasDepotContent { found.append("depot content") }
            if root.hasWorkshopManifest { found.append("Workshop manifest") }
            out.say("  \(root.kind.rawValue): \(root.path): \(found.isEmpty ? "nothing for app \(SteamGate.appID)" : found.joined(separator: ", "))")
        }
        out.say("downloads: \(scan.downloads.count), \(scan.completeDownloads.count) complete")
        for download in scan.downloads {
            let state = download.isComplete ? "complete" : "waiting "
            out.say("  [\(state)] \(downloadLabel(download)): \(download.fileCount) files, \(ByteCount.text(download.totalBytes)), library: \(download.libraryState?.rawValue ?? "?")")
            out.say("             \(download.location.path)")
            for reason in download.reasons { out.say("             not complete: \(reason)") }
            for note in download.notes { out.say("             note: \(note)") }
        }
        for note in scan.notes { out.say("note: \(note)") }
        if !scan.steamRootExists { out.raise(exitNotFound) }
    }

    struct SteamImportDocument: Encodable {
        var steamRoot: String
        var events: [SteamImportEvent]
        var notFound: [String]
        var notes: [String]
    }

    static func eventLine(_ event: SteamImportEvent) -> String {
        let what = event.isBase ? "base installation" : "item \(event.workshopID ?? "?")"
        return "\(pad(event.kind.rawValue, 9)) \(what): \(event.detail)"
    }

    static func raiseForEvents(_ events: [SteamImportEvent], _ output: Output) {
        if events.contains(where: { $0.kind == .failed && $0.missingBytes != nil }) {
            output.raise(exitNoSpace)
        } else if events.contains(where: { $0.kind == .failed || $0.kind == .waiting }) {
            output.raise(exitPartial)
        }
    }

    static func steamImport(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--no-base", "--include-removed", "--quick", "--copy", "--force"], values: ["--quiet-seconds", "--depot-quiet-seconds"])
        var ids: [String] = []
        for text in arguments.positional {
            guard let id = WorkshopID.normalize(text) else { throw UsageError(message: "\(text) is not a Workshop id") }
            ids.append(id)
        }
        let bridge = try context.bridge(arguments)
        let store = try context.openStore()
        var importer = SteamImporter(store: store, bridge: bridge, importOptions: importOptions(from: arguments))
        let (scan, events) = importer.pass(requireStable: false, onlyIDs: ids.isEmpty ? nil : Set(ids),
                                           includeBase: !arguments.has("--no-base") && ids.isEmpty,
                                           includeRemoved: arguments.has("--include-removed"))
        let downloaded = Set(scan.downloads.compactMap(\.workshopID))
        let notFound = ids.filter { !downloaded.contains($0) }
        let out = context.output
        try out.emit(SteamImportDocument(steamRoot: scan.steamRoot, events: events, notFound: notFound, notes: scan.notes))
        if !scan.steamRootExists {
            out.say("Steam folder not found: \(scan.steamRoot)")
            out.raise(exitNotFound)
            return
        }
        for event in events {
            out.say(eventLine(event))
            for skipped in event.result?.skipped ?? [] { out.say("          note: \(skipped)") }
        }
        for id in notFound { out.say("not downloaded by Steam: \(id)") }
        let imported = events.filter { $0.kind == .imported || $0.kind == .replaced }.count
        out.say("\(imported) imported, \(events.filter { $0.kind == .unchanged }.count) unchanged, \(events.filter { $0.kind == .waiting }.count) waiting, \(events.filter { $0.kind == .failed }.count) failed")
        raiseForEvents(events, out)
        if !notFound.isEmpty { out.raise(exitNotFound) }
    }

    static func steamWatch(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, flags: ["--quick", "--copy"], values: ["--interval", "--quiet-seconds", "--depot-quiet-seconds", "--duration", "--passes"])
        guard arguments.positional.isEmpty else { throw UsageError(message: "steam watch takes no arguments") }
        let interval = try arguments.double("--interval", range: 1...3600) ?? 10
        let duration = try arguments.double("--duration", range: 0...8_640_000)
        let passes = try arguments.int("--passes", range: 1...1_000_000)
        let bridge = try context.bridge(arguments)
        let store = try context.openStore()
        var importer = SteamImporter(store: store, bridge: bridge, importOptions: importOptions(from: arguments))
        let out = context.output
        let started = context.environment.now()
        out.say("watching \(bridge.gate.steamRoot.path) every \(Int(interval)) s; a download is imported when it is complete and unchanged between two looks")
        var passNumber = 0
        var failed = false
        while true {
            passNumber += 1
            let (scan, events) = importer.pass(requireStable: true, repeatWaiting: false)
            if passNumber == 1, !scan.steamRootExists { out.say("Steam folder not found yet: \(scan.steamRoot)") }
            for event in events {
                try out.emitLine(event)
                out.say("\(date(Int64(context.environment.now().timeIntervalSince1970)))  \(eventLine(event))")
                if event.kind == .failed { failed = true }
            }
            if let passes, passNumber >= passes { break }
            if let duration, context.environment.now().timeIntervalSince(started) >= duration { break }
            if context.environment.shouldStop() || Task.isCancelled { break }
            // Sleep in short pieces, so that a signal ends the watch promptly.
            var remaining = interval
            while remaining > 0, !context.environment.shouldStop(), !Task.isCancelled {
                let piece = min(0.5, remaining)
                await context.environment.sleep(piece)
                remaining -= piece
            }
            if context.environment.shouldStop() || Task.isCancelled { break }
        }
        out.say("watch ended after \(passNumber) look\(passNumber == 1 ? "" : "s")")
        if failed { out.raise(exitPartial) }
    }

    // MARK: wanted

    static func wanted(_ raw: [String], _ context: Context) async throws {
        guard let action = raw.first else { throw UsageError(message: "wanted needs an action: import, lists, show, delete, plan, commands, console or progress") }
        let rest = Array(raw.dropFirst())
        switch action {
        case "import": try await wantedImport(rest, context)
        case "lists": try wantedLists(rest, context)
        case "show": try wantedShow(rest, context)
        case "delete": try wantedDelete(rest, context)
        case "plan": try wantedPlan(rest, context)
        case "commands": try wantedCommands(rest, context)
        case "console": try wantedConsole(rest, context)
        case "progress": try wantedProgress(rest, context)
        default: throw UsageError(message: "unknown wanted action \(action)")
        }
    }

    struct WantedImportDocument: Encodable {
        var summary: LibraryStore.WantedImportSummary
        var source: String
        var declaredTotal: Int?
        var complete: Bool?
        var missingPages: [Int]
        var rejectedLines: [String]
        var notes: [String]
    }

    static func listKind(_ text: String?) throws -> WantedList.Kind? {
        guard let text else { return nil }
        guard let kind = WantedList.Kind(rawValue: text.lowercased()) else {
            throw UsageError(message: "--kind must be one of \(WantedList.Kind.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        return kind
    }

    static func wantedImport(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, flags: ["--append", "--no-favourites"], values: ["--list", "--kind", "--collection", "--as-collection"])
        let explicitKind = try listKind(arguments.value("--kind"))
        let out = context.output

        if let collection = arguments.value("--collection") {
            guard arguments.positional.isEmpty else { throw UsageError(message: "--collection takes no files") }
            guard let id = WorkshopID.fromAddressOrID(collection) else { throw UsageError(message: "\(collection) is neither a collection id nor a collection address") }
            let store = try context.openStore()
            let client = WorkshopClient(configuration: context.environment.clientConfiguration)
            let contents = try await client.collectionItems(id: id)
            guard !contents.itemIDs.isEmpty else { throw LibraryError.invalid("collection \(id) holds no items") }
            let name = arguments.value("--list") ?? "collection-\(id)"
            let summary = try store.saveWantedList(name: name, kind: explicitKind ?? .collection, source: "collection \(id) through the Steam Web API",
                                                   declaredTotal: contents.itemIDs.count, entries: contents.itemIDs.map { WantedEntry(workshopID: $0) },
                                                   append: arguments.has("--append"), markFavourites: !arguments.has("--no-favourites"))
            var notes = contents.notes
            if let collectionName = arguments.value("--as-collection") {
                if !(try store.collections().contains(where: { $0.name.lowercased() == collectionName.lowercased() })) {
                    try store.createCollection(name: collectionName, workshopCollectionID: id)
                }
                let added = try store.addToCollection(name: collectionName, keys: contents.itemIDs)
                notes.append("\(added) items added to the library collection \(collectionName)")
            }
            try out.emit(WantedImportDocument(summary: summary, source: "collection \(id)", declaredTotal: contents.itemIDs.count, complete: true,
                                              missingPages: [], rejectedLines: [], notes: notes))
            out.say("\(summary.list): \(summary.total) items from collection \(id) (\(summary.added) new, \(summary.present) already in the library)")
            for note in notes { out.say("note: \(note)") }
            out.say("next: metadata refresh (sizes and titles), then wanted plan")
            return
        }

        guard !arguments.positional.isEmpty else { throw UsageError(message: "wanted import needs files, or --collection <id or address>") }
        guard arguments.value("--as-collection") == nil else { throw UsageError(message: "--as-collection goes with --collection") }
        // File names in natural order: subs-2 before subs-10.
        let files = arguments.positional.map { folderURL($0) }.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        var pages: [(name: String, page: SavedPage)] = []
        var textEntries: [WantedEntry] = []
        var rejected: [String] = []
        var formats: Set<WantedSource.Format> = []
        for file in files {
            let parsed = try WantedSource.read(file)
            formats.insert(parsed.format == .text ? .text : .html)
            if let page = parsed.page {
                pages.append((file.lastPathComponent, page))
            } else {
                textEntries += parsed.entries
                rejected += parsed.rejectedLines.map { "\(file.lastPathComponent), \($0)" }
            }
        }
        guard formats.count == 1 else { throw LibraryError.invalid("saved pages and text lists cannot be mixed in one import") }
        let store = try context.openStore()

        var entries: [WantedEntry]
        var kind: WantedList.Kind
        var defaultName: String
        var declaredTotal: Int?
        var complete: Bool?
        var missingPages: [Int] = []
        var notes: [String] = []
        let source: String
        if !pages.isEmpty {
            let set = try WantedPageSet.combine(pages)
            entries = set.entries
            declaredTotal = set.declaredTotal
            complete = set.isComplete
            missingPages = set.missingPages
            notes = set.notes
            source = "\(pages.count) saved page\(pages.count == 1 ? "" : "s")"
            switch set.kind {
            case .subscriptions:
                kind = .subscriptions
                defaultName = "subscriptions"
            case .favourites:
                kind = .favourites
                defaultName = "favourites"
            case .ownFiles:
                kind = .own
                defaultName = "own"
            case .collection:
                kind = .collection
                defaultName = set.collectionID.map { "collection-\($0)" } ?? "collection"
            case .unknownList, .signIn:
                guard let explicitKind else {
                    throw LibraryError.invalid("the pages do not say which list they are; name it with --kind subscriptions, favourites, own, collection or custom")
                }
                kind = explicitKind
                defaultName = explicitKind == .custom ? "manual" : explicitKind.rawValue
            }
        } else {
            entries = textEntries
            kind = .custom
            defaultName = "manual"
            source = "\(files.count) text file\(files.count == 1 ? "" : "s")"
        }
        if let explicitKind {
            kind = explicitKind
            if pages.isEmpty { defaultName = explicitKind == .custom ? "manual" : explicitKind.rawValue }
        }
        guard !entries.isEmpty else {
            throw LibraryError.invalid("no Workshop items were found in \(files.map(\.lastPathComponent).joined(separator: ", "))")
        }
        var seen: Set<String> = []
        entries = entries.filter { seen.insert($0.workshopID).inserted }
        let summary = try store.saveWantedList(name: arguments.value("--list") ?? defaultName, kind: kind, source: source, declaredTotal: declaredTotal,
                                               entries: entries, append: arguments.has("--append"), markFavourites: !arguments.has("--no-favourites"))
        try out.emit(WantedImportDocument(summary: summary, source: source, declaredTotal: declaredTotal, complete: complete,
                                          missingPages: missingPages, rejectedLines: rejected, notes: notes))
        out.say("\(summary.list) (\(summary.kind.rawValue)): \(summary.total) items from \(source) (\(summary.added) new, \(summary.present) already in the library)")
        if summary.favouritesMarked > 0 { out.say("\(summary.favouritesMarked) items marked as favourites, in the order of the list") }
        if let declaredTotal {
            if complete == true {
                out.say("complete: the source says \(declaredTotal) entries and \(entries.count) were found")
            } else {
                out.say("NOT complete: the source says \(declaredTotal) entries, \(entries.count) were found")
                if !missingPages.isEmpty {
                    out.say("missing pages: \(missingPages.prefix(40).map { String($0) }.joined(separator: ", "))\(missingPages.count > 40 ? " and more" : "")")
                }
            }
        }
        for line in rejected { out.say("not an id: \(line)") }
        for note in notes { out.say("note: \(note)") }
        out.say("next: metadata refresh (sizes and titles), then wanted plan")
        if complete == false || !rejected.isEmpty { out.raise(exitPartial) }
    }

    static func wantedLists(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.isEmpty else { throw UsageError(message: "wanted lists takes no arguments") }
        let lists = try context.openStore().wantedLists()
        try context.output.emit(lists)
        for list in lists {
            context.output.say("\(pad(list.name, 24)) \(pad(list.kind.rawValue, 14)) \(list.itemCount) items, \(list.presentCount) in the library, updated \(date(list.updatedAt))")
        }
        context.output.say("\(lists.count) list\(lists.count == 1 ? "" : "s")")
    }

    static func wantedShow(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.count == 1 else { throw UsageError(message: "wanted show needs one list name") }
        let items = try context.openStore().wantedItems(list: arguments.positional[0])
        try context.output.emit(items)
        for item in items {
            context.output.say("\(pad(String(item.position), 5)) \(pad(item.workshopID, 12)) \(item.present ? "present" : "wanted ") \(item.title ?? "")")
        }
        context.output.say("\(items.count) item\(items.count == 1 ? "" : "s")")
    }

    static func wantedDelete(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.count == 1 else { throw UsageError(message: "wanted delete needs one list name") }
        try context.openStore().deleteWantedList(name: arguments.positional[0])
        try context.output.emit(["deleted": arguments.positional[0]])
        context.output.say("deleted the wanted list \(arguments.positional[0]) (items and favourites stay)")
    }

    static let planValues: Set<String> = ["--list", "--order", "--floor-gib", "--free-gib", "--base-reserve-mib"]

    struct PlanParameters {
        var order = PlanOrder.favouritesFirst
        var lists: [String] = []
        var floor: Int64?
        var free: Int64?
        var reserve: Int64?

        /// Reads and checks the options; nothing is opened here.
        init(_ arguments: Arguments) throws {
            if let text = arguments.value("--order") {
                guard let parsed = PlanOrder(rawValue: text.lowercased()) else {
                    throw UsageError(message: "--order must be one of \(PlanOrder.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                order = parsed
            }
            lists = arguments.all("--list")
            let gib = Double(ByteCount.gibibyte)
            floor = try arguments.double("--floor-gib", range: 0...1_000_000).map { Int64($0 * gib) }
            free = try arguments.double("--free-gib", range: 0...1_000_000).map { Int64($0 * gib) }
            reserve = try arguments.double("--base-reserve-mib", range: 0...1_000_000).map { Int64($0 * Double(ByteCount.mebibyte)) }
        }

        func plan(in store: LibraryStore) throws -> SizePlan {
            try store.sizePlan(lists: lists.isEmpty ? nil : lists, order: order, freeBytes: free, floorBytes: floor, baseReserveBytes: reserve)
        }
    }

    static func wantedPlan(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--all-rows"], values: planValues)
        guard arguments.positional.isEmpty else { throw UsageError(message: "wanted plan takes options only") }
        let parameters = try PlanParameters(arguments)
        let plan = try parameters.plan(in: context.openStore())
        let out = context.output
        try out.emit(plan)
        guard !plan.lists.isEmpty else {
            out.say("no wanted lists yet: wanted import <files> or wanted import --collection <id>")
            return
        }
        out.say("lists: \(plan.lists.joined(separator: ", "))   order: \(plan.order.rawValue)")
        out.say("\(pad("kind", 12)) \(pad("total", 6)) \(pad("present", 8)) \(pad("wanted", 7)) \(pad("wanted size", 12)) \(pad("no size", 8)) unavailable")
        for total in plan.totals {
            out.say("\(pad(total.kind, 12)) \(pad(String(total.count), 6)) \(pad(String(total.present), 8)) \(pad(String(total.wanted), 7)) \(pad(ByteCount.text(total.wantedBytes), 12)) \(pad(String(total.unknownSize), 8)) \(total.unavailable)")
        }
        out.say("wanted and not in the library: \(plan.wantedCount) items, \(ByteCount.text(plan.wantedBytes))\(plan.unknownSizeCount > 0 ? " (\(plan.unknownSizeCount) without a known size: run metadata refresh)" : "")")
        out.say("already in the library: \(plan.presentCount)   no longer on the Workshop or not a wallpaper: \(plan.unavailableCount)")
        if plan.notPublicCount > 0 {
            out.say("not public: \(plan.notPublicCount) items of your own lists that the Workshop does not show (removed, or private or friends-only); they stay in the download lists, since your signed-in Steam may still get them")
        }
        let budget = plan.budget
        if let free = budget.freeBytes, let available = budget.availableBytes {
            out.say("free: \(ByteCount.text(free))   must stay free: \(ByteCount.text(budget.floorBytes))   set aside for the base installation: \(ByteCount.text(budget.baseReserveBytes))   left for wallpapers: \(ByteCount.text(available))")
            out.say("fits: \(plan.fitCount) of \(plan.wantedCount - plan.unknownSizeCount) items with a known size, \(ByteCount.text(plan.fitBytes))")
        } else {
            out.say("free space is unknown; nothing is marked as fitting")
        }
        out.say("")
        out.say("\(pad("#", 5)) \(pad("id", 12)) fav \(pad("kind", 8)) \(pad("size", 10)) \(pad("running sum", 12)) fits  title")
        var number = 0
        for row in plan.rows {
            guard arguments.has("--all-rows") || row.status == .wanted || row.status == .notPublic else { continue }
            number += 1
            let fits: String
            switch row.status {
            case .wanted: fits = row.fits.map { $0 ? "yes " : "no  " } ?? "?   "
            case .present: fits = "have"
            case .unavailable: fits = "gone"
            case .notPublic: fits = "priv"
            case .notAWallpaper: fits = "n/a "
            }
            out.say("\(pad(String(number), 5)) \(pad(row.workshopID, 12)) \(row.favourite ? " * " : "   ") \(pad(row.kind, 8)) \(pad(row.sizeBytes.map { ByteCount.text($0) } ?? "?", 10)) \(pad(row.cumulativeBytes.map { ByteCount.text($0) } ?? "", 12)) \(fits)  \(row.title)")
        }
    }

    struct CommandsDocument: Encodable {
        var commands: DownloadCommands
        var written: [String]
    }

    static func wantedCommands(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--fits-only"], values: planValues.union(["--format", "--limit", "--command", "--per-file", "--install-dir", "--out", "--per-line"]))
        guard arguments.positional.isEmpty else { throw UsageError(message: "wanted commands takes options only") }
        var options = LibraryStore.CommandOptions()
        if let perLine = arguments.value("--per-line") {
            if perLine == "auto" {
                options.commandsPerLine = try context.openStore().consoleCalibration().commandsPerLine
            } else {
                options.commandsPerLine = try arguments.int("--per-line", range: 1...ConsoleCalibration.maximumBatch) ?? 1
            }
        }
        if let format = arguments.value("--format") {
            guard let parsed = DownloadCommands.Format(rawValue: format.lowercased()) else { throw UsageError(message: "--format must be console or steamcmd") }
            options.format = parsed
        }
        options.fittingOnly = arguments.has("--fits-only")
        options.limit = try arguments.int("--limit", range: 1...1_000_000)
        if let command = arguments.value("--command") { options.consoleCommand = command }
        if let perFile = try arguments.int("--per-file", range: 1...1000) { options.itemsPerFile = perFile }
        options.installDirectory = arguments.value("--install-dir")
        if let directory = options.installDirectory, directory.hasPrefix("/") {
            // SteamCMD writes its own steamapps below this folder: never inside a Steam folder.
            try context.writeGate().requireOutside(URL(fileURLWithPath: directory), what: "the SteamCMD install folder")
        }
        let parameters = try PlanParameters(arguments)
        let plan = try parameters.plan(in: context.openStore())
        let commands = try LibraryStore.downloadCommands(plan: plan, options: options)
        let out = context.output
        var written: [String] = []
        if let folder = arguments.value("--out") {
            let url = folderURL(folder)
            // Nothing of ours is ever written into a Steam folder.
            try context.writeGate().requireOutside(url, what: "the command lists")
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                for file in commands.files {
                    let target = url.appendingPathComponent(file.name)
                    try Data(file.text.utf8).write(to: target, options: .atomic)
                    written.append(target.path)
                }
            } catch {
                throw LibraryError.io("cannot write the command lists to \(url.path): \(error.localizedDescription)")
            }
        }
        try out.emit(CommandsDocument(commands: commands, written: written))
        if arguments.value("--out") != nil {
            out.say("\(commands.itemCount) items, \(ByteCount.text(commands.totalBytes)) in \(written.count) file\(written.count == 1 ? "" : "s")")
            for path in written { out.say("  \(path)") }
            out.say("left out: \(commands.skippedPresent) already in the library, \(commands.skippedUnavailable) not downloadable, \(commands.skippedNotFitting) that do not fit")
            if commands.notPublicIncluded > 0 { out.say("included: \(commands.notPublicIncluded) items that the Workshop does not show publicly (they download only if your account may see them)") }
        } else if !out.json {
            guard commands.files.count <= 1 else {
                throw UsageError(message: "\(commands.files.count) script files: name a folder for them with --out")
            }
            // Only the command lines, so that the output can be pasted or redirected as it is.
            for file in commands.files {
                for line in file.text.split(separator: "\n") { out.line(String(line)) }
            }
        }
        if commands.itemCount == 0 { out.say("nothing to download: every wanted item is in the library, unavailable, or left out by the options") }
    }

    // MARK: metadata

    static func metadata(_ raw: [String], _ context: Context) async throws {
        guard let action = raw.first else { throw UsageError(message: "metadata needs an action: refresh or show") }
        let rest = Array(raw.dropFirst())
        switch action {
        case "refresh": try await metadataRefresh(rest, context)
        case "show": try metadataShow(rest, context)
        default: throw UsageError(message: "unknown metadata action \(action)")
        }
    }

    static func metadataRefresh(_ raw: [String], _ context: Context) async throws {
        let arguments = try Arguments(raw, flags: ["--all", "--previews"], values: ["--stale-hours", "--preview-cache-mib"])
        var ids: [String] = []
        for text in arguments.positional {
            guard let id = WorkshopID.fromAddressOrID(text) else { throw UsageError(message: "\(text) is not a Workshop id") }
            ids.append(id)
        }
        let staleHours = try arguments.int("--stale-hours", range: 0...1_000_000)
        let cacheMiB = try arguments.int("--preview-cache-mib", range: 1...1_000_000)
        let store = try context.openStore()
        if ids.isEmpty {
            let known = try store.knownWorkshopIDs()
            if arguments.has("--all") {
                ids = known
            } else {
                let staleSeconds = staleHours.map { Int64($0) * 3600 }
                ids = try store.idsNeedingMetadata(among: known, maximumAge: staleSeconds)
                if arguments.has("--previews") {
                    let seen = Set(ids)
                    let knownSet = Set(known)
                    ids += try store.idsWithoutPreview().filter { !seen.contains($0) && knownSet.contains($0) }
                }
            }
        }
        let out = context.output
        guard !ids.isEmpty else {
            try out.emit(MetadataRefreshSummary())
            out.say("nothing to refresh: every known Workshop id has metadata (use --all or --stale-hours N to fetch again)")
            return
        }
        let limit = cacheMiB.map { Int64($0) * ByteCount.mebibyte } ?? PreviewCache.defaultMaximumBytes
        let client = WorkshopClient(configuration: context.environment.clientConfiguration)
        let summary = try await store.refreshMetadata(ids: ids, client: client, fetchPreviews: arguments.has("--previews"), previewLimitBytes: limit)
        try out.emit(summary)
        out.say("asked about \(summary.requested) ids: \(summary.available) available, \(summary.unavailable) not found (removed, or not public), \(summary.collections) collections, \(summary.otherApp) of other applications\(summary.unanswered > 0 ? ", \(summary.unanswered) without a clear answer" : "")")
        if arguments.has("--previews") {
            out.say("previews: \(summary.previewsFetched) fetched, \(summary.previewsFailed) failed, \(summary.previewsEvicted) dropped from the cache for space")
        }
        for problem in summary.problems { out.say("note: \(problem)") }
        if summary.previewsFailed > 0 || summary.unanswered > 0 { out.raise(exitPartial) }
    }

    static func metadataShow(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.count == 1, let id = WorkshopID.fromAddressOrID(arguments.positional[0]) else {
            throw UsageError(message: "metadata show needs one Workshop id")
        }
        let store = try context.openStore()
        guard let record = try store.metadata(workshopID: id) else {
            throw LibraryError.notFound("no metadata stored for \(id); run metadata refresh \(id)")
        }
        let out = context.output
        try out.emit(record)
        out.say("id: \(record.workshopID)   status: \(record.status.rawValue) (result \(record.result))")
        out.say("title: \(record.title ?? "-")")
        out.say("kind: \(record.kind ?? "-")   rating: \(record.contentRating ?? "-")   size: \(record.fileSize.map { ByteCount.text($0) } ?? "-")")
        out.say("tags: \(record.tags.isEmpty ? "-" : record.tags.joined(separator: ", "))")
        out.say("created: \(date(record.timeCreated))   updated: \(date(record.timeUpdated))   fetched: \(date(record.fetchedAt))")
        out.say("subscriptions: \(record.subscriptions.map { String($0) } ?? "-")   favourited: \(record.favorited.map { String($0) } ?? "-")")
        out.say("preview: \(record.previewFile.map { store.paths.previewCache.appendingPathComponent($0).path } ?? "not cached")")
    }
}
