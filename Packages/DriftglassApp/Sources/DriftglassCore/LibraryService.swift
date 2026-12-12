import Foundation
import LibraryKit

/// Where the library lives and what it may be asked, for one run of the application. The real run
/// uses `standard`; tests and the self-test name a temporary library root, a fake Steam tree and a
/// stubbed Web API.
public struct LibraryEnvironment: Sendable {
    public var libraryRoot: URL
    /// The Steam folder the read-only bridge looks at. The real Steam folder of the account stays
    /// guarded whatever is named here.
    public var steamRoot: URL
    /// Replaces the free-space reading of the store (the self-test, tests).
    public var freeSpace: (@Sendable (URL) -> Int64?)?
    /// Replaces the free-space floor of the store (5 GiB).
    public var minimumFreeBytes: Int64?
    public var bridgePolicy = SteamBridge.Policy()
    public var now: @Sendable () -> Date = { Date() }
    public var workshop = WorkshopClient.Configuration()
    public var verification: ImportOptions.Verification = .full
    /// Metadata older than this is asked for again (seconds).
    public var metadataMaximumAge: Int64 = 24 * 3600
    /// At most this many children of a dropped folder are imported in one go.
    public var maximumFolderChildren = 2000
    /// Replaces the free-space floor of «Перенести с Windows…» (6 GiB, increment 9 contract).
    public var windowsFloorBytes: Int64?
    /// Whether a Steam client runs (increment 11): the process table by default; tests and the
    /// self-test answer it themselves.
    public var steamIsRunning: @Sendable () -> Bool = { ProcessList.steamClientIsRunning() }
    /// What the catalogue of the tab «Мастерская» asks through (increment 11). nil: Steam's public
    /// pages, signed out, under rule 6 of the contract (`WorkshopCatalog.live`). Tests and the
    /// self-test give an in-memory transport; no run of theirs reaches the network.
    public var catalogTransport: (any WorkshopTransport)?
    public var catalogConfiguration = WorkshopCatalog.Configuration()

    public static let steamRootVariable = "DRIFTGLASS_STEAM_ROOT"
    /// The client name sent to the Steam Web API: generic, nothing about this Mac or its owner.
    public static let clientName = "driftglass/0.4"

    public init(libraryRoot: URL, steamRoot: URL) {
        self.libraryRoot = libraryRoot
        self.steamRoot = steamRoot
        workshop.userAgent = LibraryEnvironment.clientName
    }

    /// The library below the application's folder and the Steam folder of this account
    /// (`DRIFTGLASS_STEAM_ROOT` names another one, as it does for `driftglass-library`).
    public static func standard(paths: AppPaths, environment: [String: String] = ProcessInfo.processInfo.environment) -> LibraryEnvironment {
        var steamRoot = SteamGate.defaultSteamRoot
        if let named = environment[steamRootVariable], named.hasPrefix("/") {
            steamRoot = URL(fileURLWithPath: named, isDirectory: true).standardizedFileURL
        }
        var made = LibraryEnvironment(libraryRoot: paths.libraryRoot, steamRoot: steamRoot)
        // 1.1.0: pages and thumbnails are kept on disk, so a start from the Steam row is not cold.
        made.catalogConfiguration.diskCache = WorkshopDiskCache(directory: paths.workshopCacheDirectory)
        return made
    }
}

/// Why a download in the Steam folders is not taken yet, with what the reason is made of
/// (LibraryKit's type; the string table puts it into Russian: `Text.steamWaitReason`).
public typealias SteamWaitReason = LibraryKit.SteamWaitReason

/// Why something was not done, in a shape the string table can put into words.
public enum LibraryFailure: Sendable, Equatable, Error {
    /// The import would leave less than the floor free.
    case noSpace(needed: Int64, free: Int64, floor: Int64, missing: Int64)
    case sourceChanged
    case steamRefused(String)
    /// A folder of the Steam client that Steam has not finished writing: the bridge's reasons
    /// in LibraryKit's words, and the same reasons in parts for the string table.
    case steamUnfinished(String, [SteamWaitReason] = [])
    /// A folder inside Steam's content folders that is no download of Wallpaper Engine.
    case steamNotADownload
    case busy
    case newerDatabase(found: Int, supported: Int)
    case network(String)
    case verificationFailed(String)
    case notFound(String)
    /// The library's own words for everything else.
    case other(String)
    case notAWallpaper
    case emptyFolder
    case missingOnDisk
    case stockItem
    /// The wallpaper is on a display and the agent did not take it off: its copy is not deleted.
    case stillShowing
    case notWorkshopAddress
    case noItemsInSource
    /// Saved pages and text lists in one import.
    case mixedSources
    case cannotWrite(path: String, reason: String)

    public init(_ error: Error) {
        guard let library = error as? LibraryError else {
            if let failure = error as? LibraryFailure {
                self = failure
            } else {
                self = .other(DisplayText.clean("\(error)", limit: 400))
            }
            return
        }
        switch library {
        case .insufficientSpace(let needed, let free, let floor):
            self = .noSpace(needed: needed, free: free, floor: floor, missing: max(0, needed + floor - free))
        case .sourceChanged: self = .sourceChanged
        case .steamAccessDenied(let what): self = .steamRefused(DisplayText.clean(what, limit: 400))
        case .busy: self = .busy
        case .schemaTooNew(let found, let supported): self = .newerDatabase(found: found, supported: supported)
        case .network(let what): self = .network(DisplayText.clean(what, limit: 400))
        case .verificationFailed(let what): self = .verificationFailed(DisplayText.clean(what, limit: 400))
        case .notFound(let what): self = .notFound(DisplayText.clean(what, limit: 400))
        case .database, .io, .invalid: self = .other(DisplayText.clean(library.description, limit: 400))
        }
    }
}

/// What became of one path that was added.
public struct ImportLine: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case imported, replaced, unchanged
        /// The base installation (a folder with `assets/shaders`), with the number of stock wallpapers.
        case base(stockItems: Int)
        case failed(LibraryFailure)
    }

    public var path: String
    public var title: String
    public var key: String?
    public var outcome: Outcome
    public var bytes: Int64 = 0
    /// The base files were taken from a Steam download whose end Steam has not logged.
    public var provisional = false
}

/// One thing Steam has in its folders for Wallpaper Engine that the library has not taken yet.
public struct SteamArrival: Sendable, Equatable {
    public var isBase: Bool
    public var workshopID: String?
    public var bytes: Int64
    public var fileCount: Int
    /// Seconds since anything in its folder changed.
    public var quietSeconds: Double
    /// Why the library has not taken it yet (the bridge's reasons). Empty when it gave none.
    public var reasons: [SteamWaitReason] = []

    public init(isBase: Bool, workshopID: String?, bytes: Int64, fileCount: Int, quietSeconds: Double, reasons: [SteamWaitReason] = []) {
        self.isBase = isBase
        self.workshopID = workshopID
        self.bytes = bytes
        self.fileCount = fileCount
        self.quietSeconds = quietSeconds
        self.reasons = reasons
    }
}

/// What the read-only bridge sees, for the status line and the live line.
public struct SteamStatus: Sendable, Equatable {
    public var steamFound = false
    public var base: BaseState = .missing
    /// Finished downloads that an import would take now: wallpapers, and the base files.
    public var readyItems = 0
    public var baseReady = false
    /// Downloads that are still being written, or have not been quiet for long enough.
    public var arriving: [SteamArrival] = []
    /// Wallpapers in the Steam folder whose copy the owner deleted from the library.
    public var removedEarlier = 0
    /// Downloads the last import could not take.
    public var failing = 0
    /// The refusal for lack of space that the last look met, with the numbers of that moment.
    /// The numbers move with every look; they are for the tooltip, not for a message.
    public var spaceRefusal: LibraryFailure?

    public init() {}

    /// Wallpapers waiting for an import, the base files counted as one.
    public var waitingCount: Int { readyItems + (baseReady ? 1 : 0) }
}

/// What one look at the Steam folders did.
public struct SteamLook: Sendable, Equatable {
    public struct Taken: Sendable, Equatable {
        public var isBase: Bool
        public var title: String
        public var replaced: Bool
        public var provisional: Bool
        public var stockItems: Int
    }

    public var status = SteamStatus()
    public var taken: [Taken] = []
    /// The base files were provisional and Steam has now logged the end of their download.
    public var baseConfirmed = false
    public var failures: [LibraryFailure] = []
    /// Ids that were asked for by name and are not in the Steam folders.
    public var notDownloaded: [String] = []
    /// Asked for by name, found, and not complete yet.
    public var stillArriving: [String] = []
    /// Increment 11: what the Steam client's own files say (its list, its jobs, the row), after
    /// the library's `subscriptions` and `downloads` were brought in line with them.
    public var client: ClientLook?
    /// Round 3: the marks «Обновление» and «удалено из Мастерской, копия сохранена» of the present
    /// Workshop items after this look (LibraryKit's `updateMarks`, no network); nil when the
    /// library could not say.
    public var updateMarks: [UpdateMark]?

    public init() {}

    public var changedLibrary: Bool { !taken.isEmpty || baseConfirmed || client?.removedCopies.isEmpty == false }
}

/// The wanted lists in numbers.
public struct WantedSummary: Sendable, Equatable {
    public struct ListInfo: Sendable, Equatable {
        public var name: String
        public var kind: String
        public var itemCount: Int
        public var presentCount: Int
    }

    public var lists: [ListInfo] = []
    public var wantedCount = 0
    public var wantedBytes: Int64 = 0
    public var unknownSizeCount = 0
    public var notPublicCount = 0
    public var unavailableCount = 0
    public var presentCount = 0
    public var freeBytes: Int64?
    public var floorBytes: Int64 = 0
    public var baseReserveBytes: Int64 = 0
    public var availableBytes: Int64?
    public var fitCount = 0
    public var fitBytes: Int64 = 0
    /// Ids without a clear answer of the Web API yet, or with an old one.
    public var needingMetadata = 0
    /// Wallpapers that are not here and have a preview address and no picture in the cache.
    public var needingPreviews = 0

    public init() {}
}

/// What importing a wanted list did.
public struct WantedImportReport: Sendable, Equatable {
    public var listName: String
    public var kind: String
    public var total: Int
    public var added: Int
    public var present: Int
    public var favouritesMarked: Int
    /// What the source said it holds, when it said so.
    public var declaredTotal: Int?
    public var complete: Bool?
    public var missingPages: [Int] = []
    public var rejectedLines: Int = 0
    /// The pages did not say which list they are; it was stored as a list of its own.
    public var kindGuessed = false
}

/// Console lines for the next wallpapers of the plan.
public struct CommandBatch: Sendable, Equatable {
    public var text: String
    public var itemCount: Int
    public var totalBytes: Int64
    public var notPublicIncluded: Int
    /// Wanted wallpapers that were left out because they do not fit or have no known size.
    public var leftOut: Int
}

public struct MetadataReport: Sendable, Equatable {
    public var asked = 0
    public var answered = 0
    public var notPublic = 0
    public var unanswered = 0
    public var previewsWanted = 0
    public var previewsFetched = 0
    public var previewsFailed = 0
    /// Set when a request failed; what was fetched before it is kept.
    public var failure: LibraryFailure?

    public init() {}
}

public enum MetadataPhase: Sendable, Equatable { case details, previews }

/// What the owner chose for one wallpaper, as the library keeps it (`item_settings`).
public struct SavedSettings: Sendable, Equatable {
    /// His values for the wallpaper's user properties, by property name.
    public var properties: [String: PropertyValue] = [:]
    /// The sound of this wallpaper; nil until he chose (a wallpaper is silent then). The library
    /// keeps it as `muted`; the loudness is `options.volume`.
    public var soundOn: Bool?
    /// Whether a web wallpaper may reach the outside network. Off until he turns it on.
    public var networkAllowed = false
    /// The playback options he changed (loudness, rate, scaling, background, flip, frame-rate
    /// limit); a nil value is one he left alone.
    public var options = OptionValues()
    /// The scene engine he asked for; nil lets the agent choose (`auto`).
    public var engine: String?

    public init(properties: [String: PropertyValue] = [:], soundOn: Bool? = nil, networkAllowed: Bool = false,
                options: OptionValues = OptionValues(), engine: String? = nil) {
        self.properties = properties
        self.soundOn = soundOn
        self.networkAllowed = networkAllowed
        self.options = options
        self.engine = engine
    }
}

/// A playlist of the library as the window shows it.
public struct PlaylistInfo: Sendable, Equatable, Identifiable {
    public struct Item: Sendable, Equatable {
        public var key: String
        public var title: String
        public var kind: ItemKind
        /// False for a wallpaper that is not downloaded: it is left out when the playlist plays.
        public var isPresent: Bool
        /// False also for a wallpaper that is here and cannot be shown on a Mac (a program for
        /// Windows): it stays in the playlist and is left out when the playlist plays.
        public var isPlayable: Bool { isPresent && Text.kindNotPlayable(kind, title: title) == nil }

        public init(key: String, title: String, kind: ItemKind, isPresent: Bool) {
            self.key = key
            self.title = title
            self.kind = kind
            self.isPresent = isPresent
        }
    }

    public var name: String
    public var options: PlaylistOptions
    public var items: [Item]

    public init(name: String, options: PlaylistOptions = PlaylistOptions(), items: [Item] = []) {
        self.name = name
        self.options = options
        self.items = items
    }

    public var id: String { name }
    public var keys: [String] { items.map(\.key) }
    /// The wallpapers that play: downloaded, and of a kind a Mac can show.
    public var presentCount: Int { items.filter(\.isPlayable).count }
    public var missingCount: Int { items.filter { !$0.isPresent }.count }
    /// Wallpapers that are here and cannot be shown on a Mac (programs for Windows).
    public var notPlayableCount: Int { items.filter { $0.isPresent && !$0.isPlayable }.count }
    public func contains(_ key: String) -> Bool { items.contains { $0.key == key } }

    /// Whether this is the playlist an agent names in its status. Names are compared without
    /// regard to case, as the library does.
    public func isNamed(_ other: String) -> Bool { PlaylistInfo.nameKey(name) == PlaylistInfo.nameKey(other) }

    public static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }
}

/// A playlist with what the library says about each wallpaper it can play: the folder the agent
/// is given and what is saved for it. The model turns this into the `set-playlist` request.
public struct ResolvedPlaylist: Sendable, Equatable {
    public var name: String
    public var options: PlaylistOptions
    /// The downloaded wallpapers of the playlist in its order, at most what the agent takes.
    public var items: [SettingsSubject]
    /// Wallpapers of the playlist that are not downloaded and were left out.
    public var notDownloaded: Int
    /// Wallpapers past the agent's limit of items that were left out.
    public var overLimit: Int
    /// Wallpapers that are here and cannot be shown on a Mac (programs for Windows); left out.
    public var notPlayable: Int = 0
}

/// What was cleared up after a run that was cut short in the middle of an import or a removal.
public struct RecoveryReport: Sendable, Equatable {
    /// Half-made copies and folders on their way out that a dead process left; they were removed.
    public var removedLeftovers = 0
    /// Titles of complete copies that had no record yet; they are in the grid again.
    public var adopted: [String] = []

    public init(removedLeftovers: Int = 0, adopted: [String] = []) {
        self.removedLeftovers = removedLeftovers
        self.adopted = adopted
    }

    public var isEmpty: Bool { removedLeftovers == 0 && adopted.isEmpty }
}

/// Everything the settings panel needs of one wallpaper that the library can say.
public struct SettingsSubject: Sendable, Equatable {
    public var key: String
    public var title: String
    public var kind: ItemKind
    /// The folder the agent is given; nil while the files are not in the library.
    public var folderPath: String?
    /// What the item declares; nil when it is not downloaded or cannot be read.
    public var declaration: WallpaperDeclaration?
    /// Why the declaration could not be read.
    public var declarationFailure: WallpaperDeclaration.ReadError?
    public var saved: SavedSettings
    /// What the scene's own description offers (increment 6: mouse parallax); nil for anything
    /// that is not a scene or a scene that cannot be read.
    public var sceneTraits: SceneTraits? = nil
    /// The library's scan found that the files read the sound (a scene's shaders or scripts).
    public var readsAudioByFiles = false
    /// The colour tables of the library's base files («Фильтр изображений»).
    public var colourTables: [ColourTable] = []
    /// The presets the owner saved for this wallpaper («Ваши пресеты»).
    public var presets: [PresetInfo] = []
    /// What the library knows of it as a Workshop file; nil for a stock or local wallpaper.
    public var workshop: WorkshopDetails? = nil
    /// Round 2 of increment 11: the defaults «Применить ко всем» stored for wallpapers without a
    /// choice of their own (the shared options only; `volume` among them).
    public var defaults = OptionValues()
    /// The wallpaper says in its `project.json` that it reads the sound (`supportsaudioprocessing`).
    public var declaresAudio = false

    /// The kind that is shown: the declaration knows the item behind a preset.
    public var shownKind: ItemKind { declaration?.kind ?? kind }
    /// What the wallpaper plays with: his saved options, and the defaults for those he left alone.
    public var effectiveOptions: OptionValues { saved.options.filled(from: defaults) }
}

/// The one place of the application that talks to LibraryKit. Every call blocks and is meant for
/// `run`, which keeps library work on one queue off the main thread; the metadata calls are
/// asynchronous because they wait for the network.
public final class LibraryService: @unchecked Sendable {
    public let environment: LibraryEnvironment
    private let queue = DispatchQueue(label: "local.driftglass.app.library", qos: .userInitiated)
    private let lock = NSLock()
    private var opened: LibraryStore?
    private var importer: SteamImporter?
    private var client: WorkshopClient?
    private var madeCatalog: WorkshopCatalog?
    private var lastFailure: [String: String] = [:]
    /// What opening the library cleared up, until someone asks (`takeRecovery`).
    private var foundAtOpening: LibraryStore.RecoverySummary?

    public init(environment: LibraryEnvironment) {
        self.environment = environment
    }

    /// Runs blocking library work on the library queue and gives the result back.
    public func run<T: Sendable>(_ work: @escaping @Sendable (LibraryService) throws -> T) async -> Result<T, LibraryFailure> {
        await withCheckedContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: .success(try work(self)))
                } catch {
                    continuation.resume(returning: .failure(LibraryFailure(error)))
                }
            }
        }
    }

    /// Puts blocking library work on the library queue before it returns, so that work queued by
    /// two calls runs in the order of the calls. (`run` is an asynchronous function that is not
    /// bound to an actor: its caller is suspended first and the work is queued a moment later,
    /// so a caller that decides something and then calls `run` can be overtaken in between.)
    /// `completion` is called on the library queue.
    public func enqueue<T: Sendable>(_ work: @escaping @Sendable (LibraryService) throws -> T,
                                     completion: @escaping @Sendable (Result<T, LibraryFailure>) -> Void) {
        queue.async {
            do {
                completion(.success(try work(self)))
            } catch {
                completion(.failure(LibraryFailure(error)))
            }
        }
    }

    // MARK: - Opening

    private var storeOptions: LibraryStore.Options {
        var options = LibraryStore.Options()
        if let freeSpace = environment.freeSpace { options.freeSpace = freeSpace }
        if let floor = environment.minimumFreeBytes { options.minimumFreeBytes = floor }
        options.now = environment.now
        // The Steam folders this run looks at are guarded for the store as well.
        var gate = SteamGate(steamRoot: environment.steamRoot)
        gate.addLibraryFolders()
        options.steamGate = gate
        return options
    }

    /// The store, opened (and created) on first use. Opening also clears up what a run that was
    /// cut short left in the library folder: half-made copies go, complete copies without a
    /// record are registered (`takeRecovery` says what was found).
    public func store() throws -> LibraryStore {
        try lock.withLock {
            if let opened { return opened }
            let store = try LibraryStore(root: environment.libraryRoot, options: storeOptions)
            opened = store
            // Another program importing at this moment keeps the import lock: its work is not touched.
            if let found = try? store.recoverLeftovers(), !found.isEmpty { foundAtOpening = found }
            return store
        }
    }

    /// True while files of the library are being copied or deleted (an import, a removal, the
    /// opening of the library). Never waits: the window asks it before it lets the application end.
    public var fileWorkInProgress: Bool {
        // The lock is held only while the library is being opened, which may clear up leftovers.
        guard lock.try() else { return true }
        defer { lock.unlock() }
        return opened?.isWritingFiles ?? false
    }

    private func report(_ summary: LibraryStore.RecoverySummary, store: LibraryStore) -> RecoveryReport {
        let titles = summary.adopted.map { key -> String in
            let title = DisplayText.clean((try? store.item(key: key))?.title ?? "")
            return title.isEmpty ? key : title
        }
        return RecoveryReport(removedLeftovers: summary.removed.count, adopted: titles)
    }

    /// What opening the library cleared up; nil when there was nothing, and after it was asked once.
    public func takeRecovery() throws -> RecoveryReport? {
        let store = try store()
        guard let found = lock.withLock({ () -> LibraryStore.RecoverySummary? in
            defer { foundAtOpening = nil }
            return foundAtOpening
        }) else { return nil }
        return report(found, store: store)
    }

    /// Clears up again, for "Обновить": what a killed import left since the library was opened.
    public func recover() throws -> RecoveryReport {
        let store = try store()
        var found = lock.withLock { () -> LibraryStore.RecoverySummary in
            defer { foundAtOpening = nil }
            return foundAtOpening ?? LibraryStore.RecoverySummary()
        }
        if let now = try? store.recoverLeftovers() {
            found.removed += now.removed
            found.adopted += now.adopted
        }
        return report(found, store: store)
    }

    /// The gate of the Steam folders this run looks at: the store's own once the library is open.
    private func steamGate() -> SteamGate {
        if let store = try? store() { return store.options.steamGate }
        var gate = SteamGate(steamRoot: environment.steamRoot)
        gate.addLibraryFolders()
        return gate
    }

    private func workshopClient() -> WorkshopClient {
        lock.withLock {
            if let client { return client }
            let made = WorkshopClient(configuration: environment.workshop)
            client = made
            return made
        }
    }

    /// The catalogue of the tab «Мастерская»: one for the application, made on first use (its
    /// ten-minute memory of pages lives in it).
    public var catalog: WorkshopCatalog {
        lock.withLock {
            if let madeCatalog { return madeCatalog }
            let made = environment.catalogTransport.map { WorkshopCatalog(transport: $0, configuration: environment.catalogConfiguration) }
                ?? WorkshopCatalog.live(configuration: environment.catalogConfiguration)
            madeCatalog = made
            return made
        }
    }

    func bridge() -> SteamBridge {
        SteamBridge(steamRoot: environment.steamRoot, policy: environment.bridgePolicy, now: environment.now)
    }

    var importOptions: ImportOptions {
        var options = ImportOptions()
        options.verification = environment.verification
        // What the owner picks in the window is not a Workshop item because of its name alone:
        // a personal folder named "2024" stays a local item.
        options.folderNameRule = .confirmed
        return options
    }

    // MARK: - Reading

    static func entry(_ item: LibraryItem, store: LibraryStore, hasSavedSettings: Bool) -> LibraryEntry {
        var size: Int64? = item.filesPresent ? item.sizeBytes : nil
        var notPublic = false
        if !item.filesPresent, let id = item.workshopID, let metadata = try? store.metadata(workshopID: id) {
            size = metadata.fileSize
            notPublic = metadata.result == 9
        }
        let title = DisplayText.clean(item.title)
        // A project without a `type` is no defect (`Text.isOrdinaryItemRemark`).
        let issues = item.issues.map { DisplayText.clean($0) }.filter { !$0.isEmpty && !Text.isOrdinaryItemRemark($0) }
        let preview = store.previewURL(of: item)?.path
        // A video that ships no preview picture: the grid makes one from the video itself.
        var video: String?
        if preview == nil, item.filesPresent, item.kind.lowercased() == "video", let file = item.payloadFile, let folder = store.folder(of: item),
           let url = ItemFiles.resolve(file, in: folder), FileManager.default.isReadableFile(atPath: url.path) {
            video = url.path
        }
        var entry = made(item: item, store: store, title: title, preview: preview, size: size, issues: issues, notPublic: notPublic,
                         hasSavedSettings: hasSavedSettings, video: video)
        // Round 2: the marks of the tile. Approved is the Workshop's tag; a portrait wallpaper
        // carries one of the Portrait resolution tags.
        var tags = item.tags
        if item.origin == .workshop, let id = item.workshopID, let metadata = try? store.metadata(workshopID: id) { tags += metadata.tags }
        entry.isApproved = tags.contains { $0.caseInsensitiveCompare("Approved") == .orderedSame }
        entry.isPortrait = tags.contains { $0.lowercased().hasPrefix("portrait") }
        return entry
    }

    private static func made(item: LibraryItem, store: LibraryStore, title: String, preview: String?, size: Int64?, issues: [String], notPublic: Bool,
                             hasSavedSettings: Bool, video: String?) -> LibraryEntry {
        return LibraryEntry(
            id: item.key,
            title: title.isEmpty ? (item.workshopID.map { Text.untitledWorkshopItem($0) } ?? Text.untitled) : title,
            kind: ItemKind(name: item.kind),
            origin: LibraryEntry.Origin(rawValue: item.origin.rawValue) ?? .local,
            workshopID: item.workshopID,
            folderPath: store.folder(of: item)?.path,
            previewPath: preview,
            tags: item.tags.map { DisplayText.clean($0, limit: 60) }.filter { !$0.isEmpty },
            isFavourite: item.isFavourite,
            isPresent: item.filesPresent,
            sizeBytes: size,
            note: item.filesPresent && !issues.isEmpty ? issues.prefix(3).joined(separator: "; ") : nil,
            notPublic: notPublic, hasSavedSettings: hasSavedSettings, videoPath: video)
    }

    static func baseState(_ status: LibraryStatus) -> BaseState {
        guard status.basePresent else { return .missing }
        if let why = status.baseProvisional, !why.isEmpty { return .provisional(DisplayText.clean(why, limit: 400)) }
        return .present
    }

    /// One reading of the library for the grid. With `installed` (round 2 of increment 11) the
    /// wallpapers are one page of «Установлено» as its filter column, order and page size leave
    /// it; the search field, «Избранные» and the collection come from `filter`. Without it the
    /// reading is the one of the increments before.
    public func snapshot(filter: LibraryFilter, installed: InstalledPageRequest? = nil) throws -> LibrarySnapshot {
        let store = try store()
        if let installed {
            let text = filter.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A collection that was deleted meanwhile narrows nothing (the model then drops it
            // from the filter and reads again).
            let collection = try filter.collection.flatMap { name in try store.collections().contains { $0.name == name } ? name : nil }
            // 1.1.1 touch-up: the place (a playlist that is gone holds nothing; the model then
            // goes back to «Главная»).
            let listing = try store.installedListing(InstalledQuery(filter: installed.filter, text: text.isEmpty ? nil : text,
                                                                    favouritesOnly: filter.favouritesOnly, collection: collection,
                                                                    playlist: filter.place.playlistName, outsidePlaylists: filter.place == .main,
                                                                    page: installed.page, perPage: installed.perPage))
            let withSettings = try store.keysWithSettings()
            var entries = listing.items.map { LibraryService.entry($0, store: store, hasSavedSettings: withSettings.contains($0.key)) }
            if installed.filter.sort == .name {
                // By the title the tile shows: a Workshop file without a title of its own is
                // shown as «Обои Мастерской <id>» and stands where that name belongs (within its page).
                let descending = installed.filter.descending
                entries.sort { left, right in
                    let order = DisplayText.titleOrder(left.title, right.title)
                    if order == .orderedSame { return left.id < right.id }
                    return descending ? order == .orderedDescending : order == .orderedAscending
                }
            }
            var snapshot = try finish(entries: entries, store: store)
            snapshot.installed = InstalledPageInfo(filteredCount: listing.filteredCount, totalCount: listing.totalCount, page: listing.page,
                                                   pageCount: listing.pageCount, perPage: listing.perPage, ratedCount: listing.ratedCount,
                                                   isFiltering: listing.isFiltering, starRatings: listing.starRatings)
            return snapshot
        }
        var query = ItemQuery()
        let text = filter.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { query.text = text }
        if let kind = filter.kind { query.kinds = [kind.rawValue] }
        if filter.favouritesOnly { query.favourite = true }
        query.collection = filter.collection
        switch filter.presence {
        case .all: break
        case .present: query.presence = .present
        case .missing: query.presence = .missing
        }
        switch filter.sort {
        case .title: query.sort = .title
        case .added: query.sort = .added
        case .recent: query.sort = .recent
        case .size: query.sort = .title
        case .updated: query.sort = .updated
        }
        if let rating = filter.rating { query.ratings = [rating] }
        let withSettings = try store.keysWithSettings()
        var entries = try store.search(query).map { LibraryService.entry($0, store: store, hasSavedSettings: withSettings.contains($0.key)) }
        if filter.sort == .title {
            // SQLite orders without regard to case only for ASCII; the window wants Russian order.
            entries.sort { left, right in
                let order = DisplayText.titleOrder(left.title, right.title)
                return order == .orderedSame ? left.id < right.id : order == .orderedAscending
            }
        }
        if filter.sort == .size {
            // Largest first; on disk for a wallpaper that is here, the Workshop's size otherwise;
            // unknown sizes last, by title.
            entries.sort { left, right in
                switch (left.sizeBytes, right.sizeBytes) {
                case let (a?, b?) where a != b: return a > b
                case (_?, nil): return true
                case (nil, _?): return false
                default:
                    let order = DisplayText.titleOrder(left.title, right.title)
                    return order == .orderedSame ? left.id < right.id : order == .orderedAscending
                }
            }
        }
        return try finish(entries: entries, store: store)
    }

    /// What every reading adds to its wallpapers: the Steam client's state of each, the counts,
    /// the collections, the playlists.
    private func finish(entries found: [LibraryEntry], store: LibraryStore) throws -> LibrarySnapshot {
        var entries = found
        // Increment 11: where each Workshop item stands in the client's list and what the library
        // waits for.
        let subscriptions = (try? subscriptionStates()) ?? [:]
        var jobs: [String: DownloadJob] = [:]
        for job in (try? store.downloads(activeOnly: true)) ?? [] { jobs[job.workshopID] = job }
        if !subscriptions.isEmpty || !jobs.isEmpty {
            entries = entries.map { entry in
                guard let id = entry.workshopID else { return entry }
                var entry = entry
                let record = subscriptions[id]
                entry.subscriptionState = record?.state.rawValue
                if !entry.isPresent, let job = jobs[id] {
                    entry.clientNote = Text.downloadState(job)
                } else if record?.state == .unsubscribed {
                    entry.clientNote = SubscriptionRecord.unsubscribedInSteamText
                } else if record?.noAccess == true, !entry.isPresent {
                    entry.clientNote = DownloadJob.accessDeniedText
                }
                return entry
            }
        }
        let status = try store.status()
        var snapshot = LibrarySnapshot()
        snapshot.entries = entries
        snapshot.totalCount = status.itemCount
        snapshot.presentCount = status.presentCount
        snapshot.missingCount = status.missingCount
        snapshot.base = LibraryService.baseState(status)
        snapshot.freeBytes = status.freeBytes
        snapshot.floorBytes = status.minimumFreeBytes
        snapshot.collections = try store.collections().map { collection in
            CollectionInfo(name: collection.name, keys: try store.items(inCollection: collection.name).map(\.key))
        }
        snapshot.playlists = try playlists()
        snapshot.stripKeys = try stripKeys(store: store)
        // The marks of the tiles: Approved and Portrait come from the wallpaper's own tags and
        // the Workshop's.
        return snapshot
    }

    public func entry(key: String) throws -> LibraryEntry? {
        let store = try store()
        let withSettings = try store.keysWithSettings()
        return try store.item(key: key).map { LibraryService.entry($0, store: store, hasSavedSettings: withSettings.contains($0.key)) }
    }

    // MARK: - Adding and removing

    /// What a path that was added stands for: itself, or the wallpapers directly inside it.
    ///
    /// Where the path stands towards the Steam folders is asked first, before anything in it is
    /// looked at: a folder of Steam that is not on the allow-list is refused without being listed,
    /// and Steam's own content folders are listed through the gate.
    func expand(_ path: String) -> (sources: [String], failure: LibraryFailure?) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let gate = steamGate()
        switch gate.classify(url) {
        case .denied(let why):
            return ([], .steamRefused(DisplayText.clean(why, limit: 400)))
        case .allowed(let location):
            // An allow-listed file that is no content (a log, a manifest) is no wallpaper.
            guard location.rule.isContent else { return ([], .notAWallpaper) }
            if location.isContentBase {
                var sources: [String] = []
                for child in (try? gate.children(of: location)) ?? [] where gate.entryKind(child) == .directory {
                    sources.append(child.path)
                    if sources.count >= environment.maximumFolderChildren { break }
                }
                return sources.isEmpty ? ([], .emptyFolder) : (sources, nil)
            }
            // An item or depot folder (the bridge decides whether it is finished), or something
            // inside one (the library refuses it in its own words).
            return ([url.path], nil)
        case .outside:
            break
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return ([], .missingOnDisk) }
        if !isDirectory.boolValue {
            return LibraryStore.isVideoFile(url) ? ([url.path], nil) : ([], .notAWallpaper)
        }
        if FileManager.default.fileExists(atPath: url.appendingPathComponent("project.json").path) || LibraryStore.isBaseInstallation(url) {
            return ([url.path], nil)
        }
        let children = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var sources: [String] = []
        for child in children {
            // A Steam folder among the children is not looked into.
            guard gate.classify(child) == .outside else { continue }
            if FileManager.default.fileExists(atPath: child.appendingPathComponent("project.json").path) || LibraryStore.isVideoFile(child) {
                sources.append(child.standardizedFileURL.path)
            }
            if sources.count >= environment.maximumFolderChildren { break }
        }
        return sources.isEmpty ? ([], .emptyFolder) : (sources, nil)
    }

    /// A refusal for lack of space with the numbers of this moment.
    /// The reasons of the bridge with every text that comes from a file or a log made safe to
    /// show (a file name, a result word of Steam's log).
    static func shown(_ reasons: [SteamWaitReason]) -> [SteamWaitReason] {
        reasons.map { reason in
            var clean = reason
            clean.text = DisplayText.clean(reason.text, limit: 400)
            clean.detail = reason.detail.map { DisplayText.clean($0, limit: 160) }
            // The only command a reason may carry is the one for the base files.
            if clean.command != nil { clean.command = SteamCommands.base }
            return clean
        }
    }

    private func spaceFailure(missing: Int64, store: LibraryStore) -> LibraryFailure? {
        guard let free = store.options.freeSpace(store.paths.root) else { return nil }
        let floor = store.options.minimumFreeBytes
        return .noSpace(needed: max(0, missing + free - floor), free: free, floor: floor, missing: missing)
    }

    /// A folder of the Steam client that was added by hand ("Добавить…", a drop). The read-only
    /// bridge decides about it exactly as it does for the regular look: a download that is still
    /// arriving is refused with the bridge's reasons, and base files whose end Steam has not
    /// logged are taken only after the long quiet period, marked as provisional.
    private func importSteamFolder(_ location: SteamGate.Location, path: String, name: String, store: LibraryStore) -> ImportLine {
        var worker = lock.withLock { importer } ?? SteamImporter(store: store, bridge: bridge(), importOptions: importOptions)
        let (_, events) = worker.pass(requireStable: false, onlyPaths: [location.path], includeRemoved: true, repeatWaiting: true)
        lock.withLock { importer = worker }
        func line(_ outcome: ImportLine.Outcome, title: String = name, key: String? = nil, bytes: Int64 = 0, provisional: Bool = false) -> ImportLine {
            ImportLine(path: path, title: title, key: key, outcome: outcome, bytes: bytes, provisional: provisional)
        }
        guard let event = events.first else { return line(.failed(.steamNotADownload)) }
        switch event.kind {
        case .imported, .replaced, .unchanged:
            lock.withLock { lastFailure[event.path] = nil }
            if event.isBase {
                let status = try? store.status()
                return line(.base(stockItems: event.result?.stockItems ?? status?.stockCount ?? 0),
                            bytes: event.result?.sizeBytes ?? status?.baseBytes ?? 0,
                            provisional: (try? store.baseProvisional()) != nil)
            }
            let item = event.workshopID.flatMap { try? store.item(key: $0) }
            let title = DisplayText.clean(event.result?.title ?? item?.title ?? "")
            let outcome: ImportLine.Outcome = event.kind == .imported ? .imported : (event.kind == .replaced ? .replaced : .unchanged)
            return line(outcome, title: title.isEmpty ? name : title, key: event.result?.key ?? event.workshopID,
                        bytes: event.result?.sizeBytes ?? item?.sizeBytes ?? 0)
        case .waiting:
            return line(.failed(.steamUnfinished(DisplayText.clean(event.detail, limit: 400), LibraryService.shown(event.waitReasons ?? []))))
        case .failed:
            if let missing = event.missingBytes, let failure = spaceFailure(missing: missing, store: store) { return line(.failed(failure)) }
            return line(.failed(.other(DisplayText.clean(event.detail, limit: 400))))
        case .skipped:
            return line(.failed(.other(DisplayText.clean(event.detail, limit: 400))))
        }
    }

    /// Imports what was added through "Добавить…" or dropped on the window: item folders, video
    /// files, a base installation, or a folder that holds wallpapers. Every source is copied
    /// (cloned on the same volume) and never changed. `progress` is told which one is being copied.
    public func importPaths(_ paths: [String], progress: (@Sendable (_ done: Int, _ total: Int, _ name: String) -> Void)? = nil) -> [ImportLine] {
        var lines: [ImportLine] = []
        var sources: [String] = []
        var seen = Set<String>()
        for path in paths where path.hasPrefix("/") {
            let expanded = expand(path)
            if let failure = expanded.failure {
                lines.append(ImportLine(path: path, title: URL(fileURLWithPath: path).lastPathComponent, key: nil, outcome: .failed(failure)))
            }
            for source in expanded.sources where seen.insert(source).inserted { sources.append(source) }
        }
        let store: LibraryStore
        do {
            store = try self.store()
        } catch {
            return lines + sources.map { ImportLine(path: $0, title: URL(fileURLWithPath: $0).lastPathComponent, key: nil, outcome: .failed(LibraryFailure(error))) }
        }
        let gate = store.options.steamGate
        for (index, source) in sources.enumerated() {
            let url = URL(fileURLWithPath: source)
            let name = DisplayText.clean(url.lastPathComponent)
            progress?(index, sources.count, name)
            if case .allowed(let location) = gate.classify(url), location.isContentEntry {
                lines.append(importSteamFolder(location, path: source, name: name, store: store))
                continue
            }
            do {
                var isDirectory: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: source, isDirectory: &isDirectory)
                let result: ImportResult
                var isBase = false
                if !isDirectory.boolValue {
                    result = try store.importVideoFile(from: url, options: importOptions)
                } else if !FileManager.default.fileExists(atPath: url.appendingPathComponent("project.json").path), LibraryStore.isBaseInstallation(url) {
                    result = try store.importBase(from: url, options: importOptions)
                    // A base the owner imports by hand from a place outside Steam is a whole
                    // installation, not a download in progress (Steam's own depot folder went
                    // through the bridge above).
                    try store.setBaseProvisional(nil)
                    isBase = true
                } else {
                    result = try store.importItem(from: url, options: importOptions)
                }
                let title = DisplayText.clean(result.title)
                let outcome: ImportLine.Outcome
                if isBase {
                    outcome = .base(stockItems: result.stockItems ?? 0)
                } else {
                    switch result.action {
                    case .imported: outcome = .imported
                    case .replaced: outcome = .replaced
                    case .unchanged: outcome = .unchanged
                    }
                }
                lines.append(ImportLine(path: source, title: title.isEmpty ? name : title, key: isBase ? nil : result.key, outcome: outcome, bytes: result.sizeBytes))
            } catch {
                lines.append(ImportLine(path: source, title: name, key: nil, outcome: .failed(LibraryFailure(error))))
            }
        }
        progress?(sources.count, sources.count, "")
        return lines
    }

    public struct Removal: Sendable, Equatable {
        public var key: String
        public var title: String
        /// Our copy was deleted; false when there was only a record to drop.
        public var deletedFiles: Bool
        /// The record stays as a wallpaper that is not downloaded (a Workshop item).
        public var keptAsMissing: Bool
        public var failure: LibraryFailure?
        /// The record went, and with it something the owner had made for it: a favourite mark, a
        /// place in a collection or saved settings.
        public var lostMarks = false
    }

    /// Whether the owner made something for this wallpaper that goes when its record is dropped.
    func carriesMarks(_ item: LibraryItem, store: LibraryStore) throws -> Bool {
        if item.isFavourite { return true }
        if try !store.collectionNames(holding: item.key).isEmpty { return true }
        if try !store.playlistNames(holding: item.key).isEmpty { return true }
        return try store.keysWithSettings().contains(item.key)
    }

    /// Removes our copy of each wallpaper; nothing outside the library is touched. A Workshop item
    /// keeps its record (favourite mark, collections, settings) as a wallpaper that is not
    /// downloaded; a local item goes entirely; a record without files is dropped, from the wanted
    /// lists as well. What goes with a record (its favourite mark, its places in collections, its
    /// saved settings, its history) cannot be brought back: the window asks first (`RemovalPlan`).
    public func remove(keys: [String]) -> [Removal] {
        var result: [Removal] = []
        for key in keys {
            do {
                let store = try self.store()
                guard let item = try store.item(key: key) else { continue }
                let title = DisplayText.clean(item.title)
                guard item.origin != .stock else {
                    result.append(Removal(key: key, title: title, deletedFiles: false, keptAsMissing: false, failure: .stockItem))
                    continue
                }
                if item.filesPresent {
                    let keep = item.origin == .workshop
                    let marked = keep ? false : try carriesMarks(item, store: store)
                    try store.remove(key: key, forget: !keep)
                    result.append(Removal(key: key, title: title, deletedFiles: true, keptAsMissing: keep, failure: nil, lostMarks: marked))
                } else {
                    let marked = try carriesMarks(item, store: store)
                    if let id = item.workshopID { try store.dropWanted(workshopID: id) }
                    try store.remove(key: key, forget: true)
                    result.append(Removal(key: key, title: title, deletedFiles: false, keptAsMissing: false, failure: nil, lostMarks: marked))
                }
            } catch {
                result.append(Removal(key: key, title: key, deletedFiles: false, keptAsMissing: false, failure: LibraryFailure(error)))
            }
        }
        return result
    }

    // MARK: - Favourites, collections, history

    /// Returns how many marks changed.
    public func setFavourite(keys: [String], _ favourite: Bool) throws -> Int {
        let store = try store()
        var changed = 0
        for key in keys {
            if try favourite ? store.addFavourite(key: key) : store.removeFavourite(key: key) { changed += 1 }
        }
        return changed
    }

    public func createCollection(_ name: String) throws { _ = try store().createCollection(name: name) }
    public func renameCollection(_ old: String, to new: String) throws { try store().renameCollection(from: old, to: new) }
    public func deleteCollection(_ name: String) throws { try store().deleteCollection(name: name) }
    public func addToCollection(_ name: String, keys: [String]) throws -> Int { try store().addToCollection(name: name, keys: keys) }
    public func removeFromCollection(_ name: String, keys: [String]) throws -> Int { try store().removeFromCollection(name: name, keys: keys) }

    public func recordApplied(key: String, display: UInt32?) throws {
        try store().recordApplied(key: key, display: display.map { String($0) })
    }

    // MARK: - Per-wallpaper settings

    static func saved(_ settings: ItemSettings) -> SavedSettings {
        var properties: [String: PropertyValue] = [:]
        for (name, value) in settings.properties {
            switch value {
            case .bool(let flag): properties[name] = .bool(flag)
            case .number(let number): properties[name] = .number(number)
            case .string(let text): properties[name] = .string(text)
            }
        }
        let options = LibraryService.optionValues(settings.options, volume: settings.volume)
        return SavedSettings(properties: properties, soundOn: settings.muted.map { !$0 }, networkAllowed: settings.networkAllowed,
                             options: options, engine: settings.engine)
    }

    /// The library's options and loudness as the window's values.
    static func optionValues(_ options: LibraryKit.PlaybackOptions, volume: Double?) -> OptionValues {
        OptionValues(volume: volume, rate: options.rate, scaling: options.scaling, background: options.background, flip: options.flip, fps: options.fps,
                     color: options.color, brightness: options.brightness, contrast: options.contrast, saturation: options.saturation, hue: options.hue,
                     filter: options.filter, filterStrength: options.filterStrength, parallax: options.parallax,
                     audio: options.audio, position: options.position, panX: options.panX, panY: options.panY,
                     // The agent takes 10 to 1000 percent; the library keeps 1 to 1000.
                     zoom: options.zoom.map { min(max($0, OptionValues.zoomRange.lowerBound), OptionValues.zoomRange.upperBound) })
    }

    /// The window's values as the library keeps them (the loudness apart).
    static func playbackOptions(_ values: OptionValues) -> LibraryKit.PlaybackOptions {
        LibraryKit.PlaybackOptions(rate: values.rate, scaling: values.scaling, background: values.background, flip: values.flip, fps: values.fps,
                                   color: values.color, brightness: values.brightness, contrast: values.contrast, saturation: values.saturation,
                                   hue: values.hue, filter: values.filter, filterStrength: values.filterStrength, parallax: values.parallax,
                                   audio: values.audio, position: values.position, panX: values.panX, panY: values.panY, zoom: values.zoom)
    }

    static func libraryValues(_ properties: [String: PropertyValue]) -> [String: LibraryKit.PropertyValue] {
        properties.mapValues { value -> LibraryKit.PropertyValue in
            switch value {
            case .bool(let flag): return .bool(flag)
            case .number(let number): return .number(number)
            case .string(let text): return .string(text)
            }
        }
    }

    static func windowValues(_ properties: [String: LibraryKit.PropertyValue]) -> [String: PropertyValue] {
        properties.mapValues { value -> PropertyValue in
            switch value {
            case .bool(let flag): return .bool(flag)
            case .number(let number): return .number(number)
            case .string(let text): return .string(text)
            }
        }
    }

    public func savedSettings(key: String) throws -> SavedSettings {
        LibraryService.saved(try store().settings(key: key))
    }

    /// The wallpaper with what it declares (read from its folder with WEKit) and what is saved for it.
    public func settingsSubject(key: String) throws -> SettingsSubject? {
        let store = try store()
        guard let item = try store.item(key: key) else { return nil }
        let entry = LibraryService.entry(item, store: store, hasSavedSettings: false)
        var subject = SettingsSubject(key: key, title: entry.title, kind: entry.kind, folderPath: entry.folderPath, declaration: nil,
                                      declarationFailure: nil, saved: LibraryService.saved(try store.settings(key: key)))
        subject.workshop = try LibraryService.workshopDetails(item, store: store)
        subject.presets = try store.presets(itemKey: key).map(LibraryService.presetInfo)
        subject.readsAudioByFiles = item.scanSummary?.scene?.hasAudioResponse ?? false
        subject.colourTables = ColourTables.read(assets: store.paths.baseAssets)
        let defaults = try store.defaultOptions()
        subject.defaults = LibraryService.optionValues(defaults.options, volume: defaults.volume)
        if let folder = store.folder(of: item) { subject.declaresAudio = LibraryService.declaresAudio(folder: folder) }
        if let folder = store.folder(of: item) {
            subject.sceneTraits = SceneTraits.read(folder: folder)
            do {
                subject.declaration = try WallpaperDeclaration.read(folder: folder, libraryItems: store.paths.items)
            } catch let error as WallpaperDeclaration.ReadError {
                subject.declarationFailure = error
            } catch {
                subject.declarationFailure = .unreadable(DisplayText.clean("\(error)", limit: 300))
            }
        }
        return subject
    }

    /// Changes the saved settings of a wallpaper and returns what is saved afterwards.
    @discardableResult
    public func changeSettings(key: String, _ change: (inout SavedSettings) -> Void) throws -> SavedSettings {
        let store = try store()
        var settings = try store.settings(key: key)
        var saved = LibraryService.saved(settings)
        change(&saved)
        settings.properties = saved.properties.mapValues { value -> LibraryKit.PropertyValue in
            switch value {
            case .bool(let flag): return .bool(flag)
            case .number(let number): return .number(number)
            case .string(let text): return .string(text)
            }
        }
        settings.muted = saved.soundOn.map { !$0 }
        settings.volume = saved.options.volume
        settings.options = LibraryService.playbackOptions(saved.options)
        settings.engine = saved.engine.flatMap { $0.isEmpty || $0 == "auto" ? nil : $0 }
        settings.networkAllowed = saved.networkAllowed
        try store.saveSettings(settings)
        return LibraryService.saved(try store.settings(key: key))
    }

    // MARK: - Playlists

    static func playlistOptions(_ settings: LibraryKit.PlaylistSettings) -> PlaylistOptions {
        var options = PlaylistOptions(order: PlaylistOptions.Order(rawValue: settings.order.rawValue) ?? .sequence,
                        mode: PlaylistOptions.Mode(rawValue: settings.mode.rawValue) ?? .timer,
                        intervalSeconds: settings.intervalSeconds, times: settings.times,
                        transition: PlaylistOptions.Transition(rawValue: settings.transition.rawValue) ?? .fade,
                        transitionSeconds: settings.transitionSeconds)
        options.changeOnVideoEnd = settings.changeOnVideoEnd
        options.changeWhilePaused = settings.changeWhilePaused
        options.beginFirst = settings.beginFirst
        options.intro = settings.intro
        return options
    }

    static func playlistSettings(_ options: PlaylistOptions) -> LibraryKit.PlaylistSettings {
        LibraryKit.PlaylistSettings(order: LibraryKit.PlaylistSettings.Order(rawValue: options.order.rawValue) ?? .sequence,
                                    mode: LibraryKit.PlaylistSettings.Mode(rawValue: options.mode.rawValue) ?? .timer,
                                    intervalSeconds: options.intervalSeconds, times: options.times,
                                    transition: LibraryKit.PlaylistSettings.Transition(rawValue: options.transition.rawValue) ?? .fade,
                                    transitionSeconds: options.transitionSeconds, beginFirst: options.beginFirst, intro: options.intro,
                                    changeOnVideoEnd: options.changeOnVideoEnd, changeWhilePaused: options.changeWhilePaused)
    }

    private func playlistInfo(_ playlist: Playlist, store: LibraryStore) throws -> PlaylistInfo {
        let items = try store.items(inPlaylist: playlist.name).map { item -> PlaylistInfo.Item in
            let title = DisplayText.clean(item.title)
            return PlaylistInfo.Item(key: item.key, title: title.isEmpty ? (item.workshopID.map { Text.untitledWorkshopItem($0) } ?? Text.untitled) : title,
                                     kind: ItemKind(name: item.kind), isPresent: item.filesPresent)
        }
        return PlaylistInfo(name: playlist.name, options: LibraryService.playlistOptions(playlist.settings), items: items)
    }

    /// Every playlist of the library with its wallpapers in order, in the order of a Russian interface.
    public func playlists() throws -> [PlaylistInfo] {
        let store = try store()
        return try store.playlists().map { try playlistInfo($0, store: store) }
            .sorted { DisplayText.titleOrder($0.name, $1.name) == .orderedAscending }
    }

    /// Creates a playlist and puts these wallpapers into it, in the order given. Returns how many went in.
    public func createPlaylist(_ name: String, keys: [String]) throws -> Int {
        let store = try store()
        let created = try store.createPlaylist(name: name)
        guard !keys.isEmpty else { return 0 }
        do {
            return try store.addToPlaylist(name: created.name, keys: keys)
        } catch {
            // No half-made playlist stays behind when one of the wallpapers has gone meanwhile.
            try? store.deletePlaylist(name: created.name)
            throw error
        }
    }

    /// Creates a playlist with the wallpapers of a collection, in the collection's order.
    public func createPlaylist(_ name: String, fromCollection collection: String) throws -> Int {
        let keys = try store().items(inCollection: collection).map(\.key)
        return try createPlaylist(name, keys: keys)
    }

    public func renamePlaylist(_ old: String, to new: String) throws { try store().renamePlaylist(from: old, to: new) }
    public func deletePlaylist(_ name: String) throws { try store().deletePlaylist(name: name) }
    public func addToPlaylist(_ name: String, keys: [String]) throws -> Int { try store().addToPlaylist(name: name, keys: keys) }
    public func removeFromPlaylist(_ name: String, keys: [String]) throws -> Int { try store().removeFromPlaylist(name: name, keys: keys) }

    /// Moves one wallpaper of a playlist to a place counted from 0; returns the place it now has.
    public func movePlaylistItem(_ name: String, key: String, to index: Int) throws -> Int {
        try store().movePlaylistItem(name: name, key: key, to: index)
    }

    /// Replaces the settings of a playlist; returns them as they are stored (times in order).
    public func updatePlaylist(_ name: String, options: PlaylistOptions) throws -> PlaylistOptions {
        LibraryService.playlistOptions(try store().updatePlaylist(name: name, settings: LibraryService.playlistSettings(options)))
    }

    /// The playlist as the agent can play it: its downloaded wallpapers in order, each with the
    /// folder inside the library and what is saved for it. Wallpapers that are not downloaded are
    /// left out and counted, and so are those past the agent's limit of items.
    public func resolvePlaylist(_ name: String, limit: Int = PlaylistOptions.maximumItems) throws -> ResolvedPlaylist {
        let store = try store()
        let playlist = try store.requirePlaylist(name: name)
        let all = try store.items(inPlaylist: playlist.name)
        let here = all.filter { $0.filesPresent && store.folder(of: $0) != nil }
        // A program for Windows is not handed to the agent: it would be refused at every round.
        let present = here.filter { Text.kindNotPlayable(ItemKind(name: $0.kind), title: $0.title) == nil }
        var subjects: [SettingsSubject] = []
        for item in present.prefix(max(0, limit)) {
            if let subject = try settingsSubject(key: item.key) { subjects.append(subject) }
        }
        return ResolvedPlaylist(name: playlist.name, options: LibraryService.playlistOptions(playlist.settings), items: subjects,
                                notDownloaded: all.count - here.count, overLimit: max(0, present.count - max(0, limit)),
                                notPlayable: here.count - present.count)
    }

    /// The key of the wallpaper whose files lie in this folder of the library; nil for a folder
    /// that is not an item of the library (a wallpaper someone showed with `driftglassctl`). The
    /// item is found by its place below the library root, so a stock wallpaper
    /// (`base/projects/<group>/<name>`) is found like an imported one (`items/<key>`).
    public func key(forFolder path: String) throws -> String? {
        let store = try store()
        let wanted = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let root = store.paths.root.resolvingSymlinksInPath().standardizedFileURL.path
        guard wanted.hasPrefix(root + "/") else { return nil }
        let relative = String(wanted.dropFirst(root.count + 1))
        guard !relative.isEmpty, let item = try store.item(relativePath: relative), let folder = store.folder(of: item) else { return nil }
        return folder.resolvingSymlinksInPath().standardizedFileURL.path == wanted ? item.key : nil
    }

    // MARK: - Steam (read-only)

    /// Looks at the Steam folders once. With `importing` set, finished downloads are imported:
    /// `watch` takes only what looked the same in the look before (the regular look while the
    /// window is open), `now` takes everything that is complete (the button), `only` names ids
    /// (also ones whose copy the owner deleted earlier). Nothing is ever written to a Steam folder.
    public enum LookMode: Sendable, Equatable {
        case statusOnly
        case watch
        case now
        case only([String])
    }

    /// `onDisplays`: the keys of the wallpapers a display shows now; the look deletes no copy of
    /// these (`clientSync`).
    public func steamLook(_ mode: LookMode, onDisplays: Set<String> = []) -> SteamLook {
        var look = SteamLook()
        let store: LibraryStore
        do {
            store = try self.store()
        } catch {
            look.failures = [LibraryFailure(error)]
            return look
        }
        let provisionalBefore = (try? store.baseProvisional()) != nil
        // Increment 11: the client's own list and jobs first, as LibraryKit's
        // `ClientWorkshopSession.pass` does (look, sync, import, sync again when something came).
        // The importer below is this service's one importer, so the regular look and the button
        // share what they remember about a download that was still changing.
        let client = clientSync(store: store, onDisplays: onDisplays)
        var scan: SteamScan
        var events: [SteamImportEvent] = []
        if mode == .statusOnly {
            scan = bridge().scan()
            try? store.annotate(&scan)
        } else {
            var worker = lock.withLock { importer } ?? SteamImporter(store: store, bridge: bridge(), importOptions: importOptions)
            // Round 3: «Обновлять автоматически» off holds the client's newer copy of an item
            // until his «Обновить» (`applyUpdate`), as `ClientWorkshopSession.pass` does.
            worker.holdClientUpdates = !((try? store.automaticUpdates()) ?? true)
            switch mode {
            case .watch:
                (scan, events) = worker.pass(requireStable: true, repeatWaiting: false)
            case .only(let ids):
                (scan, events) = worker.pass(requireStable: false, onlyIDs: Set(ids), includeBase: false, repeatWaiting: true)
            default:
                (scan, events) = worker.pass(requireStable: false, repeatWaiting: true)
            }
            lock.withLock { importer = worker }
        }
        var secondSync: ClientSyncSummary?
        if events.contains(where: { $0.kind == .imported || $0.kind == .replaced }) { secondSync = try? store.syncClient(client.snapshot) }
        look.client = LibraryService.clientLook(snapshot: client.snapshot, first: client.summary, second: secondSync, held: client.held, store: store)
        look.updateMarks = try? store.updateMarks(snapshot: client.snapshot)

        var settled = Set<String>()
        var failed = Set<String>()
        var held = Set<String>()
        var spaceRefusal: LibraryFailure?
        for event in events {
            switch event.kind {
            case .imported, .replaced:
                settled.insert(event.path)
                lock.withLock { lastFailure[event.path] = nil }
                let title = DisplayText.clean(event.result?.title ?? "")
                look.taken.append(SteamLook.Taken(
                    isBase: event.isBase, title: title.isEmpty ? (event.workshopID ?? "") : title, replaced: event.kind == .replaced,
                    provisional: event.isBase && (try? store.baseProvisional()) != nil, stockItems: event.result?.stockItems ?? 0))
            case .unchanged:
                settled.insert(event.path)
            case .failed:
                failed.insert(event.path)
                // The regular look meets the same refusal every time; it is said once. "The same"
                // is the kind of refusal, not its words: the words of a refusal for lack of space
                // carry the free space of that moment, which moves with every look on this Mac.
                let kind = event.missingBytes != nil ? "no-space" : event.detail
                let isNews = lock.withLock { () -> Bool in
                    let news = lastFailure[event.path] != kind
                    lastFailure[event.path] = kind
                    return news
                }
                var failure = LibraryFailure.other(DisplayText.clean(event.detail, limit: 400))
                if let missing = event.missingBytes, let space = spaceFailure(missing: missing, store: store) {
                    failure = space
                    // The numbers of this look, for the tooltip of the status line.
                    if spaceRefusal == nil { spaceRefusal = space }
                }
                if isNews || mode != .watch { look.failures.append(failure) }
            case .skipped:
                // The owner removed the copy, or imported one by hand that Steam's must not replace.
                held.insert(event.path)
            case .waiting:
                break
            }
        }

        var status = SteamStatus()
        status.spaceRefusal = spaceRefusal
        status.steamFound = scan.steamRootExists
        status.base = (try? store.status()).map(LibraryService.baseState) ?? .missing
        // Provisional before, the same files now, and no longer provisional: Steam logged the end.
        if provisionalBefore, status.base == .present, !look.taken.contains(where: \.isBase) { look.baseConfirmed = true }
        // The same wallpaper in two Steam folders: the copy that changed last is the one that counts.
        var newest: [String: Double] = [:]
        for download in scan.downloads {
            if let id = download.workshopID { newest[id] = max(newest[id] ?? 0, download.newestChange) }
        }
        var counted = Set<String>()
        let moment = environment.now().timeIntervalSince1970
        for download in scan.downloads {
            let path = download.location.path
            let isBase = download.kind == .baseDepot
            if let id = download.workshopID {
                guard download.newestChange >= (newest[id] ?? 0), counted.insert(id).inserted else { continue }
            }
            if settled.contains(path) { continue }
            let state = download.libraryState ?? .new
            if state == .imported {
                // In the library after all (another program imported it): an old refusal is over.
                lock.withLock { lastFailure[path] = nil }
                continue
            }
            if failed.contains(path) || lock.withLock({ lastFailure[path] != nil }) {
                status.failing += 1
                continue
            }
            switch state {
            case .imported:
                continue
            case .removed:
                status.removedEarlier += 1
            case .changed where held.contains(path):
                // A copy imported by hand stays; Steam's different copy is not waiting for anything.
                continue
            case .new, .changed:
                if download.isComplete {
                    if isBase { status.baseReady = true } else { status.readyItems += 1 }
                } else {
                    status.arriving.append(SteamArrival(isBase: isBase, workshopID: download.workshopID, bytes: download.totalBytes,
                                                        fileCount: download.fileCount, quietSeconds: max(0, moment - download.newestChange),
                                                        reasons: LibraryService.shown(download.waitReasons)))
                }
            }
        }
        look.status = status

        if case .only(let ids) = mode {
            let present = Dictionary(grouping: scan.downloads.filter { $0.workshopID != nil }, by: { $0.workshopID ?? "" })
            for id in ids {
                guard let found = present[id] else {
                    look.notDownloaded.append(id)
                    continue
                }
                if !found.contains(where: { settled.contains($0.location.path) || failed.contains($0.location.path) }) {
                    look.stillArriving.append(id)
                }
            }
        }
        return look
    }

    // MARK: - Wanted lists

    public func wantedSummary() throws -> WantedSummary {
        let store = try store()
        let plan = try store.sizePlan(order: .favouritesFirst)
        var summary = WantedSummary()
        summary.lists = try store.wantedLists().map {
            WantedSummary.ListInfo(name: $0.name, kind: $0.kind.rawValue, itemCount: $0.itemCount, presentCount: $0.presentCount)
        }
        summary.wantedCount = plan.wantedCount
        summary.wantedBytes = plan.wantedBytes
        summary.unknownSizeCount = plan.unknownSizeCount
        summary.notPublicCount = plan.notPublicCount
        summary.unavailableCount = plan.unavailableCount
        summary.presentCount = plan.presentCount
        summary.freeBytes = plan.budget.freeBytes
        summary.floorBytes = plan.budget.floorBytes
        summary.baseReserveBytes = plan.budget.baseReserveBytes
        summary.availableBytes = plan.budget.availableBytes
        summary.fitCount = plan.fitCount
        summary.fitBytes = plan.fitBytes
        let listed = plan.rows.map(\.workshopID)
        summary.needingMetadata = try store.idsNeedingMetadata(among: listed, maximumAge: environment.metadataMaximumAge).count
        summary.needingPreviews = try previewsWanted(store: store).count
        return summary
    }

    /// The ids of wallpapers that are not here and whose preview picture is not in the cache.
    private func previewsWanted(store: LibraryStore) throws -> [String] {
        var query = ItemQuery()
        query.presence = .missing
        let missing = Set(try store.search(query).compactMap(\.workshopID))
        return try store.idsWithoutPreview().filter { missing.contains($0) }
    }

    static func report(_ summary: LibraryStore.WantedImportSummary) -> WantedImportReport {
        WantedImportReport(listName: summary.list, kind: summary.kind.rawValue, total: summary.total, added: summary.added,
                           present: summary.present, favouritesMarked: summary.favouritesMarked)
    }

    /// Reads a public or unlisted Workshop collection through the keyless Web API and stores its
    /// items as a wanted list named after the collection id. Only the id leaves this Mac.
    public func importCollection(_ text: String) async throws -> WantedImportReport {
        guard let id = WorkshopID.fromAddressOrID(text) else { throw LibraryFailure.notWorkshopAddress }
        let store = try store()
        let contents = try await workshopClient().collectionItems(id: id)
        guard !contents.itemIDs.isEmpty else { throw LibraryFailure.noItemsInSource }
        let summary = try store.saveWantedList(name: "collection-\(id)", kind: .collection, source: "collection \(id) through the Steam Web API",
                                               declaredTotal: contents.itemIDs.count, entries: contents.itemIDs.map { WantedEntry(workshopID: $0) },
                                               append: false, markFavourites: false)
        var report = LibraryService.report(summary)
        report.declaredTotal = contents.itemIDs.count
        report.complete = true
        return report
    }

    /// Reads saved pages of the Steam Community (Safari "Page Source" or "Web Archive") or text
    /// files of ids and addresses, and adds what they list to the wanted list they belong to.
    /// Nothing of a saved page is kept except ids and titles.
    public func importWantedFiles(_ paths: [String]) throws -> WantedImportReport {
        let files = paths.map { URL(fileURLWithPath: $0) }.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        var pages: [(name: String, page: SavedPage)] = []
        var textEntries: [WantedEntry] = []
        var rejected = 0
        for file in files {
            let parsed = try WantedSource.read(file)
            if let page = parsed.page {
                pages.append((file.lastPathComponent, page))
            } else {
                textEntries += parsed.entries
                rejected += parsed.rejectedLines.count
            }
        }
        guard pages.isEmpty || textEntries.isEmpty else { throw LibraryFailure.mixedSources }
        var entries: [WantedEntry]
        var kind: WantedList.Kind = .custom
        var name = "manual"
        var declaredTotal: Int?
        var missingPages: [Int] = []
        var guessed = false
        let source: String
        if !pages.isEmpty {
            let set = try WantedPageSet.combine(pages)
            entries = set.entries
            declaredTotal = set.declaredTotal
            missingPages = set.missingPages
            source = "\(pages.count) saved page\(pages.count == 1 ? "" : "s")"
            switch set.kind {
            case .subscriptions: (kind, name) = (.subscriptions, "subscriptions")
            case .favourites: (kind, name) = (.favourites, "favourites")
            case .ownFiles: (kind, name) = (.own, "own")
            case .collection: (kind, name) = (.collection, set.collectionID.map { "collection-\($0)" } ?? "collection")
            case .unknownList, .signIn: guessed = true
            }
        } else {
            entries = textEntries
            source = "\(files.count) text file\(files.count == 1 ? "" : "s")"
        }
        var seen = Set<String>()
        entries = entries.filter { seen.insert($0.workshopID).inserted }
        guard !entries.isEmpty else { throw LibraryFailure.noItemsInSource }
        let summary = try store().saveWantedList(name: name, kind: kind, source: source, declaredTotal: declaredTotal,
                                                 entries: entries, append: true, markFavourites: true)
        var report = LibraryService.report(summary)
        report.declaredTotal = declaredTotal
        // Pages may arrive in several goes; the list is complete when it holds what the pages announce.
        if let declaredTotal { report.complete = summary.total >= declaredTotal }
        report.missingPages = report.complete == true ? [] : missingPages
        report.rejectedLines = rejected
        report.kindGuessed = guessed
        return report
    }

    // MARK: - Browsing the Workshop

    /// Where frames of videos that ship no preview picture are kept: beside the preview cache of
    /// the library, never inside an item.
    public var videoFrameDirectory: URL {
        LibraryPaths(root: environment.libraryRoot).previewCache.deletingLastPathComponent().appendingPathComponent("video-frames", isDirectory: true)
    }

    /// What the keyless Web API says about one Workshop file: a wallpaper, a collection, a file
    /// of another application, or nothing. Only the id is sent, and nothing is stored.
    public func workshopFacts(id: String) async throws -> WorkshopFacts {
        guard let id = WorkshopID.normalize(id) else { throw LibraryFailure.notWorkshopAddress }
        guard let details = try await workshopClient().fileDetails(ids: [id]).first(where: { $0.workshopID == id }) else {
            throw LibraryError.network("GetPublishedFileDetails: no clear answer for \(id)")
        }
        let kind: WorkshopFacts.Kind
        switch details.status {
        case .available: kind = .wallpaper
        case .collection: kind = .collection
        case .otherApp: kind = .otherApplication
        case .unavailable: kind = .unavailable
        }
        return WorkshopFacts(id: id, kind: kind, title: details.title.map { DisplayText.clean($0) }, itemKind: details.kind, sizeBytes: details.fileSize)
    }

    /// Where the library stands towards one Workshop file.
    public func workshopPresence(id: String) throws -> WorkshopPresence {
        let store = try store()
        var presence = WorkshopPresence()
        if let item = try store.item(key: id) {
            presence.known = true
            presence.downloaded = item.filesPresent
            let title = DisplayText.clean(item.title)
            presence.title = title.isEmpty ? nil : title
        }
        presence.lists = try store.wantedLists(containing: id).map {
            WantedSummary.ListInfo(name: $0.name, kind: $0.kind.rawValue, itemCount: $0.itemCount, presentCount: $0.presentCount)
        }
        presence.collectionList = try store.wantedLists().first { $0.name == "collection-\(id)" }.map {
            WantedSummary.ListInfo(name: $0.name, kind: $0.kind.rawValue, itemCount: $0.itemCount, presentCount: $0.presentCount)
        }
        return presence
    }

    /// Puts one Workshop file on the wanted list of the tab «Мастерская» (`browser`). Its title,
    /// size and picture follow through `refreshMetadata`, as for every other list.
    public func addBrowserItem(id: String, title: String?) throws -> WantedImportReport {
        guard let id = WorkshopID.normalize(id) else { throw LibraryFailure.notWorkshopAddress }
        let summary = try store().saveWantedList(name: WorkshopBar.listName, kind: .custom, source: "the Workshop tab of the application",
                                                 declaredTotal: nil, entries: [WantedEntry(workshopID: id, title: title)],
                                                 append: true, markFavourites: false)
        return LibraryService.report(summary)
    }

    /// Deletes a wanted list. Its wallpapers that are not downloaded, on no other list, no
    /// favourite, in no collection and without saved settings leave the library with it; the
    /// number of those is returned.
    public func deleteWantedList(_ name: String) throws -> Int {
        let store = try store()
        let ids = try store.wantedItems(list: name).filter { !$0.present }.map(\.workshopID)
        try store.deleteWantedList(name: name)
        var keep = Set<String>()
        for list in try store.wantedLists() {
            for item in try store.wantedItems(list: list.name) { keep.insert(item.workshopID) }
        }
        for collection in try store.collections() {
            for item in try store.items(inCollection: collection.name) { keep.insert(item.key) }
        }
        for playlist in try store.playlists() { keep.formUnion(try store.keys(inPlaylist: playlist.name)) }
        // Settings the owner saved for a wallpaper whose copy he deleted since are kept with its record.
        keep.formUnion(try store.keysWithSettings())
        // Increment 11: a subscription is not a row of a list. What he is subscribed to (or asked
        // to be) keeps its record, so that the Steam client's download is taken when it arrives.
        // (A row that exists only because a wanted list named it goes with its list, as before.)
        keep.formUnion(try store.subscriptions(states: [.subscribed, .pendingSubscribe]).filter { $0.source == .client }.map(\.workshopID))
        var dropped = 0
        for id in ids where !keep.contains(id) {
            guard let item = try store.item(key: id), !item.filesPresent, !item.isFavourite else { continue }
            try store.remove(key: id, forget: true)
            dropped += 1
        }
        return dropped
    }

    /// Console lines for the next wanted wallpapers, favourites first, then scenes by size.
    /// With `fittingOnly` only those that fit above the free-space floor (their size must be known).
    public func commands(limit: Int?, fittingOnly: Bool) throws -> CommandBatch {
        let store = try store()
        let plan = try store.sizePlan(order: .favouritesFirst)
        var options = LibraryStore.CommandOptions()
        options.fittingOnly = fittingOnly
        options.limit = limit
        let commands = try LibraryStore.downloadCommands(plan: plan, options: options)
        return CommandBatch(text: commands.files.first?.text ?? "", itemCount: commands.itemCount, totalBytes: commands.totalBytes,
                            notPublicIncluded: commands.notPublicIncluded, leftOut: commands.skippedNotFitting)
    }

    /// Writes every console line of the plan into a file. Never inside a Steam folder.
    public func saveCommands(to path: String) throws -> CommandBatch {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        try store().options.steamGate.requireOutside(url, what: "the command list")
        let batch = try commands(limit: nil, fittingOnly: false)
        do {
            try Data(batch.text.utf8).write(to: url, options: .atomic)
        } catch {
            throw LibraryFailure.cannotWrite(path: url.path, reason: error.localizedDescription)
        }
        return batch
    }

    // MARK: - Workshop metadata and previews

    /// Asks the Web API about every Workshop id the library knows and has no fresh answer for, then
    /// fetches the preview pictures of the wallpapers that are not here. What arrived before a
    /// failure is kept. Only item ids are sent.
    public func refreshMetadata(progress: @escaping @Sendable (_ phase: MetadataPhase, _ done: Int, _ total: Int) -> Void) async -> MetadataReport {
        var report = MetadataReport()
        do {
            let store = try store()
            let client = workshopClient()
            let ids = try store.idsNeedingMetadata(among: try store.knownWorkshopIDs(), maximumAge: environment.metadataMaximumAge)
            report.asked = ids.count
            if !ids.isEmpty {
                progress(.details, 0, ids.count)
                let summary = try await store.refreshMetadata(ids: ids, client: client) { done, total in progress(.details, done, total) }
                report.answered = summary.fetched
                report.notPublic = summary.unavailable
                report.unanswered = summary.unanswered
            }
            let wanted = try previewsWanted(store: store)
            report.previewsWanted = wanted.count
            if !wanted.isEmpty {
                progress(.previews, 0, wanted.count)
                let summary = try await store.fetchMissingPreviews(ids: wanted, client: client) { done, total in progress(.previews, done, total) }
                report.previewsFetched = summary.previewsFetched
                report.previewsFailed = summary.previewsFailed
            }
        } catch {
            report.failure = LibraryFailure(error)
        }
        return report
    }
}
