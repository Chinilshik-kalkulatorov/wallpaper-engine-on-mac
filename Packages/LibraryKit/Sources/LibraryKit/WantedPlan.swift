import Foundation

/// The order in which wanted items are planned and downloaded.
public enum PlanOrder: String, Sendable, Codable, CaseIterable {
    /// Favourites first; inside each group scenes, then web, then video, then the rest; smallest first.
    case favouritesFirst = "favourites-first"
    /// Smallest first, whatever the kind.
    case size
    /// The order of the lists as they were imported (favourites, then the other lists by name).
    case list
}

public struct PlanRow: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        /// Wanted and not in the library.
        case wanted
        /// The library already holds the files.
        case present
        /// The Workshop answered "not found" (result 9) and the id is only on lists that are not
        /// the owner's own (a collection, a hand-made list): it is taken as gone.
        case unavailable
        /// The Workshop answered "not found" (result 9) for an id on one of the owner's own lists
        /// (his subscriptions, favourites or own files). The keyless API gives that answer for a
        /// removed file and also for a private or friends-only one, which his signed-in Steam
        /// may still download; so it stays in the download lists.
        case notPublic
        /// Not a wallpaper of this application (a collection, a file of another app).
        case notAWallpaper
    }

    public var workshopID: String
    public var title: String
    public var kind: String
    /// The size the Workshop reports; nil until metadata was fetched.
    public var sizeBytes: Int64?
    public var favourite: Bool
    public var lists: [String]
    public var status: Status
    /// The sum of the sizes of the wanted rows up to and including this one, in plan order.
    public var cumulativeBytes: Int64?
    /// Whether the row is part of what fits above the free-space floor. Rows are taken in plan
    /// order and one that does not fit is passed over, so a small item after a large one can fit.
    public var fits: Bool?
}

public struct SizePlan: Codable, Sendable, Equatable {
    public struct KindTotal: Codable, Sendable, Equatable {
        public var kind: String
        public var count: Int
        public var present: Int
        public var wanted: Int
        public var unavailable: Int
        /// Answered "not found" but on one of the owner's own lists; still in the download lists.
        public var notPublic: Int
        /// The bytes of the wanted rows whose size is known.
        public var wantedBytes: Int64
        public var unknownSize: Int
    }

    public struct Budget: Codable, Sendable, Equatable {
        public var freeBytes: Int64?
        /// What must stay free.
        public var floorBytes: Int64
        /// Set aside for the base installation while the library does not hold it.
        public var baseReserveBytes: Int64
        /// What is left for wallpapers: free minus floor minus reserve, never below zero.
        public var availableBytes: Int64?
    }

    public var order: PlanOrder
    public var lists: [String]
    public var rows: [PlanRow]
    public var totals: [KindTotal]
    public var budget: Budget
    public var wantedCount: Int
    public var wantedBytes: Int64
    public var unknownSizeCount: Int
    public var presentCount: Int
    public var unavailableCount: Int
    /// Rows with status `notPublic` (they are part of the download lists, after a note).
    public var notPublicCount: Int
    public var fitCount: Int
    public var fitBytes: Int64
}

public struct DownloadCommands: Codable, Sendable, Equatable {
    public enum Format: String, Sendable, Codable, CaseIterable {
        /// One line per item for the console of the Steam client.
        case console
        /// Script files for SteamCMD (`+runscript`), without any login data.
        case steamcmd
    }

    public struct File: Codable, Sendable, Equatable {
        public var name: String
        public var text: String
        public var itemCount: Int
    }

    /// One line for the console of the Steam client: up to `CommandOptions.commandsPerLine`
    /// commands joined by "; " (increment 9). Whether the console runs more than the first of
    /// them is what `ConsoleCalibration` finds out.
    public struct Batch: Codable, Sendable, Equatable {
        /// From 1, in plan order.
        public var number: Int
        public var workshopIDs: [String]
        /// The line to copy, without a line break.
        public var line: String
    }

    public var format: Format
    public var files: [File]
    /// For the console format: the lines of `files[0]`, each with its ids. Empty for SteamCMD.
    public var batches: [Batch] = []
    /// Commands per line of the console format (1: one command per line, as before increment 9).
    public var commandsPerLine: Int = 1
    public var itemCount: Int
    public var totalBytes: Int64
    public var skippedPresent: Int
    public var skippedUnavailable: Int
    public var skippedNotFitting: Int
    /// Lines for items the Workshop did not show publicly (status `notPublic`); they download
    /// only for an account that may see them.
    public var notPublicIncluded: Int
}

extension LibraryStore {
    /// The size of the base installation on disk as `docs/03-library-recovery.md` gives it
    /// (827 MB), set aside in a plan while the library does not hold the base yet.
    public static let baseInstallationEstimate: Int64 = 827 * 1024 * 1024

    static func kindRank(_ kind: String) -> Int {
        switch kind {
        case "scene": return 0
        case "web": return 1
        case "video": return 2
        case "preset", "application": return 3
        default: return 4
        }
    }

    /// The size plan over the wanted lists: totals by kind, the cumulative table in the chosen
    /// order, and what fits above the free-space floor.
    ///
    /// - Parameters:
    ///   - lists: The wanted lists to plan; nil for all of them.
    ///   - freeBytes: Free space to plan with; nil asks the volume of the library.
    ///   - floorBytes: What must stay free; nil takes the import floor of the store.
    ///   - baseReserveBytes: Set aside for the base installation; nil takes the estimate when the
    ///     library does not hold the base, and zero when it does.
    public func sizePlan(lists: [String]? = nil, order: PlanOrder = .favouritesFirst, freeBytes: Int64? = nil,
                         floorBytes: Int64? = nil, baseReserveBytes: Int64? = nil) throws -> SizePlan {
        try locked {
            let allLists = try wantedLists()
            let chosen: [WantedList]
            if let lists {
                chosen = try lists.map { name in
                    guard let list = allLists.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                        throw LibraryError.notFound("no wanted list named \(name)")
                    }
                    return list
                }
            } else {
                chosen = allLists
            }
            // Favourites lists first, then the others by name: this is the "list" order.
            let orderedLists = chosen.sorted { ($0.kind == .favourites ? 0 : 1, $0.name.lowercased()) < ($1.kind == .favourites ? 0 : 1, $1.name.lowercased()) }

            var rows: [PlanRow] = []
            var indexByID: [String: Int] = [:]
            // Result 9 per row, and whether the row is on one of the owner's own lists.
            var notFound: Set<Int> = []
            var onOwnList: Set<Int> = []
            let ownKinds: Set<WantedList.Kind> = [.subscriptions, .favourites, .own]
            for list in orderedLists {
                let items = try database.query("""
                    SELECT w.workshop_id, w.title AS w_title, i.title AS i_title, i.kind AS i_kind, COALESCE(i.files_present, 0) AS present,
                           i.size_bytes AS i_size, (f.item_key IS NOT NULL) AS favourite,
                           m.result AS m_result, m.title AS m_title, m.kind AS m_kind, m.file_size AS m_size,
                           m.creator_app_id AS m_creator, m.consumer_app_id AS m_consumer
                    FROM wanted_items w
                    LEFT JOIN items i ON i.key = w.workshop_id
                    LEFT JOIN favourites f ON f.item_key = w.workshop_id
                    LEFT JOIN workshop_metadata m ON m.workshop_id = w.workshop_id
                    WHERE w.list_id = ? ORDER BY w.position
                    """, [.integer(list.id)])
                for row in items {
                    guard let id = row.string("workshop_id") else { continue }
                    if let existing = indexByID[id] {
                        rows[existing].lists.append(list.name)
                        if list.kind == .favourites { rows[existing].favourite = true }
                        if ownKinds.contains(list.kind) { onOwnList.insert(existing) }
                        continue
                    }
                    let present = row.bool("present")
                    var status: PlanRow.Status = present ? .present : .wanted
                    // Only 1 and 9 are answers; any other stored result (an earlier version wrote
                    // 0 for ids a reply left out) says nothing, and the row stays wanted.
                    if !present, let result = row.int("m_result") {
                        if result == 9 {
                            status = .unavailable
                            notFound.insert(rows.count)
                        } else if result != 1 {
                            status = .wanted
                        } else if row.int("m_creator") == 766 {
                            status = .notAWallpaper
                        } else if let consumer = row.int("m_consumer"), String(consumer) != SteamGate.appID {
                            status = .notAWallpaper
                        }
                    }
                    func firstNonEmpty(_ names: [String]) -> String {
                        for name in names { if let text = row.string(name), !text.isEmpty { return text } }
                        return ""
                    }
                    var kind = firstNonEmpty(["i_kind"])
                    if kind.isEmpty || kind == "unknown" { kind = firstNonEmpty(["m_kind"]) }
                    if kind.isEmpty { kind = "unknown" }
                    // Sizes outside 0 to 1 TiB are not sizes of a wallpaper (a damaged reply or
                    // record); they count as unknown, so that no sum can overflow.
                    let size: Int64? = (present ? row.int("i_size") : row.int("m_size")).flatMap { WorkshopFileDetails.plausibleSize($0) }
                    if ownKinds.contains(list.kind) { onOwnList.insert(rows.count) }
                    indexByID[id] = rows.count
                    rows.append(PlanRow(workshopID: id, title: firstNonEmpty(["i_title", "m_title", "w_title"]), kind: kind, sizeBytes: size,
                                        favourite: row.bool("favourite") || list.kind == .favourites, lists: [list.name], status: status,
                                        cumulativeBytes: nil, fits: nil))
                }
            }

            for index in notFound where onOwnList.contains(index) {
                rows[index].status = .notPublic
            }

            switch order {
            case .list:
                break
            case .size:
                rows = rows.enumerated().sorted { a, b in
                    (a.element.sizeBytes == nil ? 1 : 0, a.element.sizeBytes ?? 0, a.offset) < (b.element.sizeBytes == nil ? 1 : 0, b.element.sizeBytes ?? 0, b.offset)
                }.map(\.element)
            case .favouritesFirst:
                rows = rows.enumerated().sorted { a, b in
                    let left = (a.element.favourite ? 0 : 1, LibraryStore.kindRank(a.element.kind), a.element.sizeBytes == nil ? 1 : 0, a.element.sizeBytes ?? 0, a.offset)
                    let right = (b.element.favourite ? 0 : 1, LibraryStore.kindRank(b.element.kind), b.element.sizeBytes == nil ? 1 : 0, b.element.sizeBytes ?? 0, b.offset)
                    return left < right
                }.map(\.element)
            }

            let basePresent = FileTree.entryKind(atPath: paths.baseAssets.path) == .directory
            let free = freeBytes ?? options.freeSpace(paths.root)
            let floor = floorBytes ?? options.minimumFreeBytes
            let reserve = baseReserveBytes ?? (basePresent ? 0 : LibraryStore.baseInstallationEstimate)
            let available = free.map { max(0, $0 - floor - reserve) }

            var cumulative: Int64 = 0
            var fitBytes: Int64 = 0
            var fitCount = 0
            for index in rows.indices where rows[index].status == .wanted {
                guard let size = rows[index].sizeBytes else { continue }
                cumulative = ByteCount.sum(cumulative, size)
                rows[index].cumulativeBytes = cumulative
                if let available {
                    if ByteCount.sum(fitBytes, size) <= available {
                        fitBytes = ByteCount.sum(fitBytes, size)
                        fitCount += 1
                        rows[index].fits = true
                    } else {
                        rows[index].fits = false
                    }
                }
            }

            var totalsByKind: [String: SizePlan.KindTotal] = [:]
            for row in rows {
                var total = totalsByKind[row.kind] ?? SizePlan.KindTotal(kind: row.kind, count: 0, present: 0, wanted: 0, unavailable: 0, notPublic: 0, wantedBytes: 0, unknownSize: 0)
                total.count += 1
                switch row.status {
                case .present: total.present += 1
                case .unavailable, .notAWallpaper: total.unavailable += 1
                case .notPublic: total.notPublic += 1
                case .wanted:
                    total.wanted += 1
                    if let size = row.sizeBytes { total.wantedBytes = ByteCount.sum(total.wantedBytes, size) } else { total.unknownSize += 1 }
                }
                totalsByKind[row.kind] = total
            }
            let totals = totalsByKind.values.sorted { (LibraryStore.kindRank($0.kind), $0.kind) < (LibraryStore.kindRank($1.kind), $1.kind) }
            let wanted = rows.filter { $0.status == .wanted }
            return SizePlan(
                order: order, lists: orderedLists.map(\.name), rows: rows, totals: totals,
                budget: SizePlan.Budget(freeBytes: free, floorBytes: floor, baseReserveBytes: reserve, availableBytes: available),
                wantedCount: wanted.count, wantedBytes: wanted.reduce(0) { ByteCount.sum($0, $1.sizeBytes ?? 0) },
                unknownSizeCount: wanted.filter { $0.sizeBytes == nil }.count,
                presentCount: rows.filter { $0.status == .present }.count,
                unavailableCount: rows.filter { $0.status == .unavailable || $0.status == .notAWallpaper }.count,
                notPublicCount: rows.filter { $0.status == .notPublic }.count,
                fitCount: fitCount, fitBytes: fitBytes)
        }
    }

    public struct CommandOptions: Sendable {
        public var format: DownloadCommands.Format = .console
        /// Only the items that fit above the free-space floor.
        public var fittingOnly = false
        /// At most this many items.
        public var limit: Int?
        /// The console command: `workshop_download_item` (the default) or `download_item`.
        public var consoleCommand = "workshop_download_item"
        /// Items per SteamCMD script file.
        public var itemsPerFile = 50
        /// The `force_install_dir` of a SteamCMD script; without it the line is written as a comment.
        public var installDirectory: String?
        /// Console format only: how many commands one line holds, joined by "; " (1 to
        /// `ConsoleCalibration.maximumBatch`). `ConsoleCalibration.commandsPerLine` gives the
        /// number the library's calibration stands for.
        public var commandsPerLine = 1

        public init() {}
    }

    /// The separator of the commands in one console line.
    public static let batchSeparator = "; "

    /// The download lists for the owner, built from a plan: what is wanted, not in the library and
    /// still on the Workshop, in plan order, and the ids of his own lists that the Workshop does not
    /// show publicly (`notPublic`: they may be his private or friends-only items). The lists hold
    /// item ids and nothing else; a SteamCMD script has a `login` line with a placeholder that the
    /// owner replaces himself.
    public static func downloadCommands(plan: SizePlan, options: CommandOptions = CommandOptions()) throws -> DownloadCommands {
        guard ["workshop_download_item", "download_item"].contains(options.consoleCommand) else {
            throw LibraryError.invalid("the console command must be workshop_download_item or download_item")
        }
        guard options.itemsPerFile >= 1, options.itemsPerFile <= 1000 else {
            throw LibraryError.invalid("items per file must be between 1 and 1000")
        }
        guard (1...ConsoleCalibration.maximumBatch).contains(options.commandsPerLine) else {
            throw LibraryError.invalid("commands per line must be between 1 and \(ConsoleCalibration.maximumBatch)")
        }
        if let directory = options.installDirectory {
            guard directory.hasPrefix("/"), !directory.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\"" || $0.value == 0x7F }) else {
                throw LibraryError.invalid("the install folder must be an absolute path without quotes or control characters")
            }
        }
        var chosen: [PlanRow] = []
        var skippedNotFitting = 0
        for row in plan.rows where row.status == .wanted || row.status == .notPublic {
            if options.fittingOnly, row.fits != true {
                skippedNotFitting += 1
                continue
            }
            if let limit = options.limit, chosen.count >= limit { break }
            chosen.append(row)
        }
        var files: [DownloadCommands.File] = []
        var batches: [DownloadCommands.Batch] = []
        switch options.format {
        case .console:
            var start = 0
            while start < chosen.count {
                let end = min(chosen.count, start + options.commandsPerLine)
                let ids = chosen[start..<end].map(\.workshopID)
                let line = ids.map { "\(options.consoleCommand) \(SteamGate.appID) \($0)" }.joined(separator: batchSeparator)
                batches.append(DownloadCommands.Batch(number: batches.count + 1, workshopIDs: ids, line: line))
                start = end
            }
            let text = batches.map { $0.line + "\n" }.joined()
            files.append(DownloadCommands.File(name: "steam-console-commands.txt", text: text, itemCount: chosen.count))
        case .steamcmd:
            var start = 0
            var number = 1
            while start < chosen.count {
                let end = min(chosen.count, start + options.itemsPerFile)
                var text = "// Wallpaper Engine Workshop items \(start + 1) to \(end) of \(chosen.count), for SteamCMD: steamcmd.sh +runscript <this file>\n"
                text += "// Replace YOUR_STEAM_LOGIN with your Steam account name. Never write a password into this file:\n"
                text += "// SteamCMD asks for it, or uses the sign-in it has cached.\n"
                text += "@ShutdownOnFailedCommand 0\n"
                text += "@sSteamCmdForcePlatformType windows\n"
                if let directory = options.installDirectory {
                    text += "force_install_dir \"\(directory)\"\n"
                } else {
                    text += "// force_install_dir \"/Volumes/DISK/wallpaper-engine\"\n"
                }
                text += "login YOUR_STEAM_LOGIN\n"
                for row in chosen[start..<end] {
                    text += "workshop_download_item \(SteamGate.appID) \(row.workshopID)\n"
                }
                text += "quit\n"
                files.append(DownloadCommands.File(name: String(format: "we-items-%03d.txt", number), text: text, itemCount: end - start))
                start = end
                number += 1
            }
        }
        return DownloadCommands(
            format: options.format, files: files, batches: batches,
            commandsPerLine: options.format == .console ? options.commandsPerLine : 1, itemCount: chosen.count,
            totalBytes: chosen.reduce(0) { ByteCount.sum($0, $1.sizeBytes ?? 0) },
            skippedPresent: plan.presentCount, skippedUnavailable: plan.unavailableCount, skippedNotFitting: skippedNotFitting,
            notPublicIncluded: chosen.filter { $0.status == .notPublic }.count)
    }
}
