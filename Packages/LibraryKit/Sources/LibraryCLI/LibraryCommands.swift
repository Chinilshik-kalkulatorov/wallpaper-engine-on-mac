import Foundation
import LibraryKit

extension LibraryCLI {
    // MARK: status

    static func status(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.isEmpty else { throw UsageError(message: "status takes no arguments") }
        let store = try context.openStore()
        let status = try store.status()
        let out = context.output
        try out.emit(status)
        out.say("library: \(status.root)")
        out.say("schema: \(status.schemaVersion) (SQLite \(status.sqliteVersion))")
        out.say("items: \(status.presentCount) with files (\(ByteCount.text(status.itemBytes)) without the stock wallpapers), \(status.missingCount) known without files")
        for kind in status.kinds {
            out.say("  \(pad(kind.kind, 12)) \(kind.present) present, \(kind.missing) missing, \(ByteCount.text(kind.bytes))")
        }
        if status.basePresent {
            out.say("base installation: present, \(ByteCount.text(status.baseBytes)), \(status.baseFileCount) files, \(status.stockCount) stock wallpapers, imported \(date(status.baseImportedAt))")
            if let provisional = status.baseProvisional {
                out.say("  provisional: \(provisional)")
            }
        } else {
            out.say("base installation: not imported (scenes need its assets folder)")
        }
        out.say("favourites: \(status.favouriteCount)   collections: \(status.collectionCount)   playlists: \(status.playlistCount)   history entries: \(status.historyCount)")
        if status.wantedLists.isEmpty {
            out.say("wanted lists: none")
        } else {
            out.say("wanted lists:")
            for list in status.wantedLists {
                let declared = list.declaredTotal.map { ", the source said \($0)" } ?? ""
                out.say("  \(list.name) (\(list.kind.rawValue)): \(list.itemCount) items, \(list.presentCount) in the library\(declared)")
            }
        }
        out.say("Workshop metadata: \(status.metadataCount) records, \(status.metadataUnavailableCount) no longer on the Workshop")
        let free = status.freeBytes.map { ByteCount.text($0) } ?? "unknown"
        out.say("free space: \(free); imports keep \(ByteCount.text(status.minimumFreeBytes)) free")
    }

    // MARK: list, search, info, tags

    static let filterFlags: Set<String> = ["--favourite", "--favorite", "--present", "--missing"]
    static let filterValues: Set<String> = ["--kind", "--tag", "--collection", "--rating", "--origin", "--sort", "--limit"]

    static func makeQuery(from arguments: Arguments, text: String?) throws -> ItemQuery {
        var query = ItemQuery()
        query.text = text
        let knownKinds = ["scene", "video", "web", "application", "preset", "unknown"]
        for kind in arguments.all("--kind") {
            guard knownKinds.contains(kind.lowercased()) else { throw UsageError(message: "--kind must be one of \(knownKinds.joined(separator: ", "))") }
            query.kinds.append(kind.lowercased())
        }
        query.tags = arguments.all("--tag")
        if arguments.has("--favourite") || arguments.has("--favorite") { query.favourite = true }
        query.collection = arguments.value("--collection")
        query.ratings = arguments.all("--rating")
        if arguments.has("--present"), arguments.has("--missing") { throw UsageError(message: "--present and --missing exclude each other") }
        if arguments.has("--present") { query.presence = .present }
        if arguments.has("--missing") { query.presence = .missing }
        if let origin = arguments.value("--origin") {
            guard let parsed = ItemOrigin(rawValue: origin.lowercased()) else { throw UsageError(message: "--origin must be workshop, stock or local") }
            query.origin = parsed
        }
        if let sort = arguments.value("--sort") {
            guard let parsed = ItemQuery.Sort(rawValue: sort.lowercased()) else { throw UsageError(message: "--sort must be relevance, title, added, size or recent") }
            query.sort = parsed
        } else {
            query.sort = text == nil ? .title : .relevance
        }
        query.limit = try arguments.int("--limit", range: 1...1_000_000)
        return query
    }

    static func list(_ raw: [String], _ context: Context, search: Bool) throws {
        let arguments = try Arguments(raw, flags: filterFlags, values: filterValues)
        var text: String?
        if search {
            guard !arguments.positional.isEmpty else { throw UsageError(message: "search needs a text") }
            text = arguments.positional.joined(separator: " ")
        } else if !arguments.positional.isEmpty {
            throw UsageError(message: "list takes filters only; use search <text> for a text")
        }
        let query = try makeQuery(from: arguments, text: text)
        let store = try context.openStore()
        if let collection = query.collection, !(try store.collections().contains(where: { $0.name.lowercased() == collection.lowercased() })) {
            throw LibraryError.notFound("no collection named \(collection)")
        }
        let items = try store.search(query)
        let out = context.output
        try out.emit(items)
        for item in items { out.say(itemLine(item)) }
        out.say("\(items.count) item\(items.count == 1 ? "" : "s")")
    }

    struct InfoDocument: Encodable {
        var item: LibraryItem
        var folder: String?
        var preview: String?
        var settings: ItemSettings
        var metadata: WorkshopFileDetails?
        var collections: [String]
        var wantedLists: [String]
    }

    static func info(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.count == 1 else { throw UsageError(message: "info needs one item key") }
        let store = try context.openStore()
        let item = try store.requireItem(key: arguments.positional[0])
        let settings = try store.settings(key: item.key)
        let metadata = try item.workshopID.flatMap { try store.metadata(workshopID: $0) }
        var inCollections: [String] = []
        for collection in try store.collections() {
            if try store.items(inCollection: collection.name).contains(where: { $0.key == item.key }) { inCollections.append(collection.name) }
        }
        var inWanted: [String] = []
        if let id = item.workshopID {
            for list in try store.wantedLists() {
                if try store.wantedItems(list: list.name).contains(where: { $0.workshopID == id }) { inWanted.append(list.name) }
            }
        }
        let out = context.output
        try out.emit(InfoDocument(item: item, folder: store.folder(of: item)?.path, preview: store.previewURL(of: item)?.path,
                                  settings: settings, metadata: metadata, collections: inCollections, wantedLists: inWanted))
        out.say("key: \(item.key)")
        out.say("title: \(item.title.isEmpty ? "(no title)" : item.title)")
        out.say("kind: \(item.kind)   origin: \(item.origin.rawValue)\(item.workshopID.map { "   Workshop id: \($0)" } ?? "")")
        out.say("favourite: \(item.isFavourite ? "yes" : "no")   rating: \(item.contentRating ?? "-")")
        out.say("tags: \(item.tags.isEmpty ? "-" : item.tags.joined(separator: ", "))")
        if item.filesPresent {
            out.say("files: \(item.fileCount), \(ByteCount.text(item.sizeBytes)) in \(store.folder(of: item)?.path ?? "?")")
        } else {
            out.say("files: not in the library")
        }
        out.say("preview: \(store.previewURL(of: item)?.path ?? "-")")
        out.say("added: \(date(item.addedAt))   imported: \(date(item.importedAt))")
        if let source = item.sourcePath { out.say("imported from: \(source)") }
        if let summary = item.scanSummary {
            out.say("payload: \(summary.payload)")
            out.say("user properties: \(summary.propertyCount)   audio processing: \(summary.supportsAudioProcessing ? "yes" : "no")")
            if let scene = summary.scene {
                let kinds = scene.objectKinds.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
                out.say("scene: \(scene.objectCount) objects (\(kinds.isEmpty ? "none" : kinds)), \(scene.textureCount) textures, \(scene.shaderCount) shaders, \(scene.effectCount) effects")
                var features: [String] = []
                if scene.hasParticles { features.append("particles") }
                if scene.hasPuppets { features.append("puppets") }
                if scene.hasTextLayers { features.append("text") }
                if scene.has3DModels { features.append("3D models") }
                if scene.hasSound { features.append("sound") }
                if scene.hasAudioResponse { features.append("audio response") }
                if scene.scriptCount > 0 { features.append("\(scene.scriptCount) scripts") }
                out.say("scene features: \(features.isEmpty ? "none found" : features.joined(separator: ", "))")
                out.say("scene references not in the item: \(scene.unresolvedReferenceCount)\(scene.scannedWithAssets ? "" : " (scanned without the base assets)")")
            }
            if summary.issueCount > 0 {
                out.say("issues (\(summary.issueCount)):")
                for issue in summary.issues { out.say("  \(issue)") }
            }
        }
        if !settings.properties.isEmpty || settings.volume != nil || settings.networkAllowed {
            out.say("settings: volume \(settings.volume.map { String($0) } ?? "default"), network \(settings.networkAllowed ? "on" : "off"), \(settings.properties.count) property values")
        }
        if let metadata {
            let size = metadata.fileSize.map { ByteCount.text($0) } ?? "?"
            out.say("Workshop: \(metadata.status.rawValue), \(size), updated \(date(metadata.timeUpdated)), fetched \(date(metadata.fetchedAt))")
        }
        if !inCollections.isEmpty { out.say("collections: \(inCollections.joined(separator: ", "))") }
        if !inWanted.isEmpty { out.say("wanted lists: \(inWanted.joined(separator: ", "))") }
    }

    struct TagCount: Encodable {
        var tag: String
        var count: Int
    }

    static func tags(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        guard arguments.positional.isEmpty else { throw UsageError(message: "tags takes no arguments") }
        let store = try context.openStore()
        let counts = try store.tagCounts()
        try context.output.emit(counts.map { TagCount(tag: $0.tag, count: $0.count) })
        for entry in counts { context.output.say("\(pad(String(entry.count), 6)) \(entry.tag)") }
    }

    // MARK: import, remove, rescan, verify

    static func importOptions(from arguments: Arguments) -> ImportOptions {
        var options = ImportOptions()
        if arguments.has("--quick") { options.verification = .quick }
        if arguments.has("--copy") { options.allowClone = false }
        if arguments.has("--force") { options.force = true }
        return options
    }

    static func describe(_ result: ImportResult) -> String {
        switch result.action {
        case .unchanged:
            return "\(result.key): unchanged since the last import"
        case .imported, .replaced:
            let how = result.copiedFiles == 0 ? "cloned" : (result.clonedFiles == 0 ? "copied" : "\(result.clonedFiles) cloned, \(result.copiedFiles) copied")
            let stock = result.stockItems.map { ", \($0) stock wallpapers" } ?? ""
            return "\(result.key): \(result.action.rawValue) \(result.kind) \"\(result.title)\", \(result.fileCount) files, \(ByteCount.text(result.sizeBytes)), \(how), verified (\(result.verification.rawValue))\(stock)"
        }
    }

    struct ImportFailure: Encodable {
        var path: String
        var error: String
        var missingBytes: Int64?
    }

    struct ImportDocument: Encodable {
        var results: [ImportResult]
        var failures: [ImportFailure]
    }

    static func importFolders(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--quick", "--copy", "--force"], values: ["--workshop-id"])
        guard !arguments.positional.isEmpty else { throw UsageError(message: "import needs a folder") }
        if arguments.value("--workshop-id") != nil, arguments.positional.count != 1 {
            throw UsageError(message: "--workshop-id goes with exactly one folder")
        }
        let store = try context.openStore()
        var options = importOptions(from: arguments)
        options.workshopID = arguments.value("--workshop-id")
        var document = ImportDocument(results: [], failures: [])
        var firstError: LibraryError?
        for path in arguments.positional {
            let url = folderURL(path)
            do {
                let result = try (LibraryStore.isBaseInstallation(url) ? store.importBase(from: url, options: options) : store.importItem(from: url, options: options))
                document.results.append(result)
                context.output.say(describe(result))
                for skipped in result.skipped { context.output.say("  note: \(skipped)") }
                for note in result.notes { context.output.say("  note: \(note)") }
            } catch let error as LibraryError {
                if arguments.positional.count == 1 { throw error }
                firstError = firstError ?? error
                document.failures.append(ImportFailure(path: url.path, error: error.description, missingBytes: error.missingBytes))
                context.output.say("\(url.path): failed: \(error.description)")
            }
        }
        try context.output.emit(document)
        if firstError != nil { context.output.raise(exitPartial) }
    }

    static func remove(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--forget", "--base"])
        let store = try context.openStore()
        if arguments.has("--base") {
            guard arguments.positional.isEmpty else { throw UsageError(message: "remove --base takes no keys") }
            try store.removeBase()
            try context.output.emit(["removed": ["base"]])
            context.output.say("base installation: our copy removed")
            return
        }
        guard !arguments.positional.isEmpty else { throw UsageError(message: "remove needs an item key") }
        for key in arguments.positional { _ = try store.requireItem(key: key) }
        for key in arguments.positional {
            try store.remove(key: key, forget: arguments.has("--forget"))
            context.output.say("\(key): our copy removed\(arguments.has("--forget") ? ", record dropped" : ", record kept")")
        }
        try context.output.emit(["removed": arguments.positional])
    }

    static func rescan(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        let store = try context.openStore()
        let summary = try store.rescan(keys: arguments.positional.isEmpty ? nil : arguments.positional)
        try context.output.emit(summary)
        context.output.say("checked \(summary.checked) items, refreshed \(summary.updated), \(summary.nowMissing.count) lost their files, \(summary.adopted.count) folders registered, \(summary.stockItems) stock wallpapers")
        for key in summary.nowMissing { context.output.say("  files gone: \(key)") }
        for key in summary.adopted { context.output.say("  registered: \(key)") }
        for problem in summary.problems { context.output.say("  note: \(problem)") }
        if !summary.problems.isEmpty { context.output.raise(exitPartial) }
    }

    static func verify(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, flags: ["--base", "--quick"])
        let store = try context.openStore()
        let quick = arguments.has("--quick")
        var reports: [VerifyReport] = []
        if arguments.positional.isEmpty, !arguments.has("--base") {
            if try store.status().basePresent { reports.append(try store.verifyBase(quick: quick)) }
            for key in try store.presentKeys() { reports.append(try store.verify(key: key, quick: quick)) }
        } else {
            if arguments.has("--base") { reports.append(try store.verifyBase(quick: quick)) }
            for key in arguments.positional { reports.append(try store.verify(key: key, quick: quick)) }
        }
        try context.output.emit(reports)
        for report in reports {
            context.output.say("\(report.key): \(report.ok ? "ok" : "PROBLEMS"), \(report.checkedFiles) files checked (\(report.mode))")
            for problem in report.problems { context.output.say("  \(problem)") }
        }
        let bad = reports.filter { !$0.ok }.count
        context.output.say("\(reports.count) verified, \(bad) with problems")
        if bad > 0 { context.output.raise(exitPartial) }
    }

    // MARK: favourites

    static func favourites(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        let store = try context.openStore()
        let action = arguments.positional.first ?? "list"
        let keys = Array(arguments.positional.dropFirst())
        switch action {
        case "list":
            guard keys.isEmpty else { throw UsageError(message: "favourites list takes no arguments") }
            let items = try store.favourites()
            try context.output.emit(items)
            for item in items { context.output.say(itemLine(item)) }
            context.output.say("\(items.count) favourite\(items.count == 1 ? "" : "s")")
        case "add", "remove":
            guard !keys.isEmpty else { throw UsageError(message: "favourites \(action) needs an item key") }
            for key in keys { _ = try store.requireItem(key: key) }
            var changed: [String] = []
            for key in keys {
                let did = try (action == "add" ? store.addFavourite(key: key) : store.removeFavourite(key: key))
                if did { changed.append(key) }
                context.output.say("\(key): \(action == "add" ? (did ? "marked as favourite" : "was a favourite already") : (did ? "no longer a favourite" : "was not a favourite"))")
            }
            try context.output.emit(["changed": changed])
        default:
            throw UsageError(message: "unknown favourites action \(action)")
        }
    }

    // MARK: collections

    static func collections(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw)
        let store = try context.openStore()
        let action = arguments.positional.first ?? "list"
        let rest = Array(arguments.positional.dropFirst())
        let out = context.output
        switch action {
        case "list":
            guard rest.isEmpty else { throw UsageError(message: "collections list takes no arguments") }
            let all = try store.collections()
            try out.emit(all)
            for collection in all { out.say("\(pad(String(collection.itemCount), 5)) \(collection.name)") }
            out.say("\(all.count) collection\(all.count == 1 ? "" : "s")")
        case "create":
            guard rest.count == 1 else { throw UsageError(message: "collections create needs one name") }
            let created = try store.createCollection(name: rest[0])
            try out.emit(created)
            out.say("created the collection \(created.name)")
        case "delete":
            guard rest.count == 1 else { throw UsageError(message: "collections delete needs one name") }
            try store.deleteCollection(name: rest[0])
            try out.emit(["deleted": rest[0]])
            out.say("deleted the collection \(rest[0]) (the items stay in the library)")
        case "rename":
            guard rest.count == 2 else { throw UsageError(message: "collections rename needs the old and the new name") }
            try store.renameCollection(from: rest[0], to: rest[1])
            try out.emit(["renamed": rest[1]])
            out.say("renamed \(rest[0]) to \(rest[1])")
        case "show":
            guard rest.count == 1 else { throw UsageError(message: "collections show needs one name") }
            let items = try store.items(inCollection: rest[0])
            try out.emit(items)
            for item in items { out.say(itemLine(item)) }
            out.say("\(items.count) item\(items.count == 1 ? "" : "s")")
        case "add", "remove":
            guard rest.count >= 2 else { throw UsageError(message: "collections \(action) needs a name and item keys") }
            let keys = Array(rest.dropFirst())
            let count = try (action == "add" ? store.addToCollection(name: rest[0], keys: keys) : store.removeFromCollection(name: rest[0], keys: keys))
            try out.emit(["changed": count])
            out.say("\(count) item\(count == 1 ? "" : "s") \(action == "add" ? "added to" : "removed from") \(rest[0])")
        default:
            throw UsageError(message: "unknown collections action \(action)")
        }
    }

    // MARK: history

    static func history(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, values: ["--limit", "--display"])
        let store = try context.openStore()
        let action = arguments.positional.first ?? "list"
        let rest = Array(arguments.positional.dropFirst())
        let out = context.output
        switch action {
        case "list":
            guard rest.isEmpty else { throw UsageError(message: "history list takes no arguments") }
            let entries = try store.history(limit: try arguments.int("--limit", range: 1...100_000) ?? 50)
            try out.emit(entries)
            for entry in entries {
                out.say("\(date(entry.appliedAt))  \(pad(entry.itemKey, 12)) \(entry.display.map { "display \($0)  " } ?? "")\(entry.title ?? "")")
            }
            out.say("\(entries.count) entr\(entries.count == 1 ? "y" : "ies")")
        case "add":
            guard rest.count == 1 else { throw UsageError(message: "history add needs one item key") }
            try store.recordApplied(key: rest[0], display: arguments.value("--display"))
            try out.emit(["recorded": rest[0]])
            out.say("recorded \(rest[0])")
        case "clear":
            guard rest.isEmpty else { throw UsageError(message: "history clear takes no arguments") }
            try store.clearHistory()
            try out.emit(["cleared": true])
            out.say("history cleared")
        default:
            throw UsageError(message: "unknown history action \(action)")
        }
    }

    // MARK: settings

    static func switchValue(_ text: String, option: String) throws -> Bool {
        switch text.lowercased() {
        case "on", "true", "yes": return true
        case "off", "false", "no": return false
        default: throw UsageError(message: "\(option) must be on or off")
        }
    }

    static func describe(_ settings: ItemSettings) -> String {
        var parts = ["volume \(settings.volume.map { String($0) } ?? "default")"]
        parts.append("sound \(settings.muted.map { $0 ? "off" : "on" } ?? "not chosen")")
        parts.append("outside network \(settings.networkAllowed ? "on" : "off")")
        if let rate = settings.options.rate { parts.append("rate \(rate)") }
        if let scaling = settings.options.scaling { parts.append("scaling \(scaling)") }
        if let background = settings.options.background { parts.append("background \(background)") }
        if let flip = settings.options.flip { parts.append("flip \(flip ? "on" : "off")") }
        if let fps = settings.options.fps { parts.append("fps \(fps)") }
        parts.append("engine \(settings.engine ?? "auto")")
        return parts.joined(separator: ", ")
    }

    static func settings(_ raw: [String], _ context: Context) throws {
        let arguments = try Arguments(raw, values: ["--volume", "--network", "--property", "--unset", "--muted", "--rate", "--scaling",
                                                    "--background", "--flip", "--fps", "--engine", "--unset-option"])
        guard arguments.positional.count == 2 else { throw UsageError(message: "settings needs an action (show, set, reset) and an item key") }
        let action = arguments.positional[0]
        let key = arguments.positional[1]
        let store = try context.openStore()
        _ = try store.requireItem(key: key)
        let out = context.output
        switch action {
        case "show":
            break
        case "reset":
            try store.resetSettings(key: key)
        case "set":
            var settings = try store.settings(key: key)
            if let volume = try arguments.double("--volume", range: 0...1) { settings.volume = volume }
            if let network = arguments.value("--network") { settings.networkAllowed = try switchValue(network, option: "--network") }
            if let muted = arguments.value("--muted") { settings.muted = try switchValue(muted, option: "--muted") }
            if let rate = try arguments.double("--rate", range: PlaybackOptions.rateRange) { settings.options.rate = rate }
            if let scaling = arguments.value("--scaling") {
                guard PlaybackOptions.scalings.contains(scaling.lowercased()) else {
                    throw UsageError(message: "--scaling must be one of \(PlaybackOptions.scalings.joined(separator: ", "))")
                }
                settings.options.scaling = scaling.lowercased()
            }
            if let background = arguments.value("--background") {
                guard let parts = PlaybackOptions.colourComponents(background) else {
                    throw UsageError(message: "--background needs three numbers from 0 to 1, for example \"0 0 0\"")
                }
                settings.options.background = parts.map { PropertyValue.number($0).text }.joined(separator: " ")
            }
            if let flip = arguments.value("--flip") { settings.options.flip = try switchValue(flip, option: "--flip") }
            if let fps = try arguments.int("--fps", range: PlaybackOptions.fpsRange) { settings.options.fps = fps }
            if let engine = arguments.value("--engine") { settings.engine = engine.lowercased() == "auto" ? nil : engine }
            for name in arguments.all("--unset-option") {
                switch name.lowercased() {
                case "volume": settings.volume = nil
                case "muted": settings.muted = nil
                case "rate": settings.options.rate = nil
                case "scaling": settings.options.scaling = nil
                case "background": settings.options.background = nil
                case "flip": settings.options.flip = nil
                case "fps": settings.options.fps = nil
                case "engine": settings.engine = nil
                default: throw UsageError(message: "--unset-option takes volume, muted, rate, scaling, background, flip, fps or engine")
                }
            }
            for assignment in arguments.all("--property") {
                guard let equals = assignment.firstIndex(of: "="), equals != assignment.startIndex else {
                    throw UsageError(message: "--property needs name=value")
                }
                settings.properties[String(assignment[assignment.startIndex..<equals])] = PropertyValue.parse(String(assignment[assignment.index(after: equals)...]))
            }
            for name in arguments.all("--unset") { settings.properties[name] = nil }
            try store.saveSettings(settings)
        default:
            throw UsageError(message: "unknown settings action \(action)")
        }
        let settings = try store.settings(key: key)
        try out.emit(settings)
        out.say("\(key): \(describe(settings))")
        for (name, value) in settings.properties.sorted(by: { $0.key < $1.key }) {
            out.say("  \(name) = \(value.text)")
        }
    }
}
