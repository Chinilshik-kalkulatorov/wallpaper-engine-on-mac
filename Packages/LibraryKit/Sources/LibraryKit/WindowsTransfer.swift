import Foundation
import WEKit

// «Перенести с Windows…» (increment 9 contract): the owner copies files of his Windows PC to this
// Mac in any way he likes and chooses one or several folders or files. `windowsScan` looks at them
// (read only) and says what it found and what a transfer would do; `windowsImport` does it: item
// folders through the importer, the base installation when the library has none, the Workshop
// manifest's subscriptions as the wanted list `windows`, the playlists, the saved settings and
// presets, and it returns what was selected per monitor without applying it.
//
// Rules: nothing outside the chosen trees is opened; symbolic links below a chosen folder are
// never followed; nothing is written into the chosen trees or removed from them; a chosen folder
// inside a Steam folder of this Mac, or one that holds one, is refused (Steam's own files are read
// only through `SteamGate`); `config.json` and the acf are read with a size limit and parsers with
// a nesting limit. Paths inside `config.json` are names only.

/// What a path in `config.json` names, found by name only.
public enum WindowsItemReference: Hashable, Sendable, Codable, CustomStringConvertible {
    /// A Workshop item: `…/431960/<id>/…`, or `projects/backup/<id>`.
    case workshop(String)
    /// An own project: `projects/myprojects/<folder>`.
    case own(String)
    /// A stock wallpaper of the base installation: `projects/defaultprojects/<folder>`.
    case stock(String)

    /// `workshop:<id>`, `own:<folder>`, `stock:<folder>`.
    public var description: String {
        switch self {
        case .workshop(let id): return "workshop:\(id)"
        case .own(let name): return "own:\(name)"
        case .stock(let name): return "stock:\(name)"
        }
    }

    public var workshopID: String? {
        if case .workshop(let id) = self { return id }
        return nil
    }

    /// How two references are compared: folder names without regard to case (Windows).
    var matchKey: String {
        switch self {
        case .workshop(let id): return "workshop:" + id
        case .own(let name): return "own:" + WindowsLayout.lower(name)
        case .stock(let name): return "stock:" + WindowsLayout.lower(name)
        }
    }

    /// What a Windows path names; nil with the reason when it names no item.
    public static func from(windowsPath: String) -> (reference: WindowsItemReference?, reason: String?) {
        WindowsLayout.reference(windowsPath: windowsPath)
    }
}

/// One thing the scan or the transfer names: something not understood, not used, not done, or
/// carried over only approximately. `code` is for a program (the window puts it into Russian);
/// `text` says it in English.
public struct WindowsNote: Codable, Sendable, Equatable {
    public enum Code: String, Codable, Sendable, CaseIterable {
        // Chosen paths.
        /// A chosen path does not exist.
        case notFound = "not-found"
        /// A chosen folder is inside a Steam folder of this Mac, or holds one.
        case insideSteam = "inside-steam"
        /// A chosen folder is inside the library, or holds it.
        case insideLibrary = "inside-library"
        /// A chosen folder lies inside another chosen folder; it is looked at once.
        case overlapping
        /// Nothing of Steam or Wallpaper Engine was found in a chosen path.
        case nothingRecognised = "nothing-recognised"
        // The walk.
        /// A symbolic link where a folder or file of interest was expected; not followed.
        case symbolicLink = "symbolic-link"
        /// A folder of a copied Steam installation with the account's private files; not entered.
        case privateFolder = "private-folder"
        /// An item folder without `project.json`.
        case noProject = "no-project"
        /// A folder where a Workshop id was expected.
        case notAnID = "not-an-id"
        /// A file larger than the limit for its kind; not read.
        case tooLarge = "too-large"
        /// Not a regular file or folder where one was expected.
        case unexpectedType = "unexpected-type"
        /// Could not be read.
        case unreadable
        /// A `config.json` that is not Wallpaper Engine's.
        case notWallpaperEngine = "not-wallpaper-engine"
        /// A file that could not be parsed (JSON or KeyValues).
        case notParsed = "not-parsed"
        /// `config.json` holds the settings of another Windows user too.
        case otherUser = "other-user"
        /// A second, different `config.json`; only one is used.
        case anotherConfig = "another-config"
        /// Recognised and deliberately not read (dated backups of `config.json`, caches).
        case notRead = "not-read"
        /// The same item (or base installation) once more; one copy is used.
        case duplicate
        /// The walk stopped at its depth or folder limit.
        case walkLimit = "walk-limit"
        // config.json.
        /// A path in `config.json` that names no item.
        case unknownReference = "unknown-reference"
        /// A setting or option of Wallpaper Engine without a counterpart in Driftglass.
        case unsupported
        /// A value for a property the wallpaper does not declare.
        case notDeclared = "not-declared"
        /// A value that does not fit the property's type or range.
        case valueRefused = "value-refused"
        /// A playlist setting carried over approximately.
        case approximated
        // The transfer.
        /// The library holds this item already; nothing copied.
        case alreadyInLibrary = "already-in-library"
        /// Not copied: it would leave less than the floor free.
        case doesNotFit = "does-not-fit"
        /// The copy failed (`text` says why).
        case failed
        /// Not copied because the transfer was cancelled.
        case cancelled
        /// An own project or stock wallpaper a playlist or monitor names that is not in the library; left out.
        case missingAfterTransfer = "missing-after-transfer"
        /// Settings of a wallpaper that is not in the library yet; they are carried over by running
        /// the transfer again once it is.
        case waitsForDownload = "waits-for-download"
        /// Driftglass already has settings, a preset or a playlist under this name; kept as it is.
        case keptExisting = "kept-existing"
    }

    public var code: Code
    /// The file or folder on this Mac it is about.
    public var path: String?
    /// What it is about: an item reference, a playlist name, a property name, a monitor key.
    public var subject: String?
    public var text: String

    public init(_ code: Code, path: String? = nil, subject: String? = nil, _ text: String) {
        self.code = code
        self.path = path
        self.subject = subject
        self.text = text
    }
}

public struct WindowsTransferOptions: Sendable {
    /// What must stay free after every copy (6 GiB: what builds on this Mac need).
    public var floorBytes: Int64 = 6 * ByteCount.gibibyte
    /// How deep below a chosen folder things are recognised.
    public var maximumDepth = 12
    /// The most folders the walk looks at in all.
    public var maximumFolders = 50_000
    /// The Windows user whose settings are taken when `config.json` holds several; nil: the one
    /// with the most settings.
    public var configUser: String?
    public var verification: ImportOptions.Verification = .full
    public var allowClone = true
    public var maximumConfigBytes = 16 * 1024 * 1024
    public var maximumManifestBytes = 8 * 1024 * 1024

    public init() {}
}

/// What the transfer is doing, for a progress bar.
public struct WindowsTransferProgress: Sendable, Equatable {
    public enum Phase: String, Sendable, Codable {
        case scanning, base, items
        case wantedList = "wanted-list"
        case playlists, settings, finished
    }

    public var phase: Phase
    /// Items copied or passed over so far, of `total` (the base counts as one).
    public var done: Int
    public var total: Int
    /// The title of what is being copied.
    public var current: String?
    /// The estimated bytes of what was done so far, of `bytesTotal`.
    public var bytesDone: Int64
    public var bytesTotal: Int64
}

/// What the chosen folders and files hold, and what a transfer would do with it. Read only.
public struct WindowsScan: Codable, Sendable, Equatable {
    public struct Place: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            /// A copied Steam library (`steamapps`).
            case steamLibrary = "steam-library"
            /// Its `workshop` folder.
            case workshopFolder = "workshop-folder"
            /// A folder of Workshop item folders (`content/431960`, or a bare `431960`).
            case itemFolders = "item-folders"
            /// Wallpaper Engine's folder (`config.json`, `assets`, `projects`).
            case wallpaperEngine = "wallpaper-engine"
            /// A `config.json` of Wallpaper Engine.
            case config
            /// An `appworkshop_431960.acf`.
            case workshopManifest = "workshop-manifest"
            /// A single item folder (a folder with `project.json` that was chosen as it is).
            case itemFolder = "item-folder"
        }

        public var kind: Kind
        public var path: String
    }

    public struct Item: Codable, Sendable, Equatable {
        public enum Origin: String, Codable, Sendable {
            /// A Workshop item (Steam's folder or Wallpaper Engine's `projects/backup`).
            case workshop
            /// An own project of `projects/myprojects`; becomes a local item.
            case own
            /// A stock wallpaper of `projects/defaultprojects`; comes with the base installation.
            case stock
            /// A folder with `project.json` that was chosen as it is; becomes a local item unless
            /// its name and `project.json` agree on a Workshop id.
            case loose
        }

        public enum Plan: String, Codable, Sendable {
            /// Copied by the transfer.
            case copy
            /// The library holds it already; nothing copied.
            case inLibrary = "in-library"
            /// Comes into the library with the base installation.
            case withBase = "with-base"
            /// Another copy of the same item is used.
            case duplicate
            /// Would leave less than the floor free; not copied.
            case doesNotFit = "does-not-fit"
            /// Cannot be imported (a stock wallpaper without a base installation to bring it).
            case unusable
        }

        /// `workshop:<id>`, `own:<folder>`, `stock:<folder>`, `loose:<path>`: the item's name in
        /// this scan and in the result.
        public var reference: String
        public var origin: Origin
        public var workshopID: String?
        public var folderName: String
        public var path: String
        public var title: String
        /// WEKit's kind: scene, video, web, application, preset, unknown.
        public var kind: String
        public var sizeBytes: Int64
        public var fileCount: Int
        /// What the copy is expected to take from the free space (a clone takes next to nothing).
        public var estimatedBytes: Int64
        /// The library's key when it holds the item already.
        public var libraryKey: String?
        /// Named by a playlist or by the selection of a monitor.
        public var usedByConfig: Bool
        public var plan: Plan
        /// The place in the order of copying, from 1, for `copy`.
        public var order: Int?
    }

    public struct Base: Codable, Sendable, Equatable {
        public enum Plan: String, Codable, Sendable {
            case copy
            /// The library has a base installation already; this one is not copied.
            case inLibrary = "in-library"
            case doesNotFit = "does-not-fit"
        }

        /// Wallpaper Engine's folder whose `assets` and `projects/defaultprojects` are copied.
        public var path: String
        public var sizeBytes: Int64
        public var fileCount: Int
        public var estimatedBytes: Int64
        public var stockCount: Int
        public var plan: Plan
    }

    public struct Subscriptions: Codable, Sendable, Equatable {
        /// The acf files read.
        public var manifests: [String] = []
        /// Subscribed ids (`subscribedby` present and not 0), all manifests together.
        public var count = 0
        /// Of them, in the library already.
        public var inLibrary = 0
        /// Of them, not in the library but in the chosen folders.
        public var inChosenFolders = 0
        /// Of them, neither: they stay in the wanted list `windows` for the download plan.
        public var toDownload = 0
        /// Installed in a Windows manifest but not subscribed (left-over folders).
        public var installedNotSubscribed = 0
    }

    public struct PlaylistSummary: Codable, Sendable, Equatable {
        public var name: String
        public var itemCount: Int
        /// Items whose files the library holds after the transfer.
        public var availableAfter: Int
        /// Workshop items not in the library after the transfer: they stay in the playlist as
        /// wanted rows (and in the wanted list `windows`).
        public var wantedAfter: Int
        /// Items that are left out: own projects and stock wallpapers not in the library, and paths
        /// that name no item.
        public var leftOut: Int
        /// Wallpaper Engine's `mode` (timer, never, daytime, logon, dayofweek).
        public var mode: String?
        /// A Driftglass playlist of that name exists already (its settings are kept, missing items added).
        public var existsInLibrary: Bool
        /// The copy of a playlist loaded on a monitor, not one of the saved playlists.
        public var fromMonitor: Bool
    }

    public struct SettingsSummary: Codable, Sendable, Equatable {
        /// Wallpapers with values in `config.json`.
        public var wallpapers = 0
        /// Of them, in the library after the transfer (their values become saved settings).
        public var availableAfter = 0
        /// Of them, Workshop items not in the library yet (run the transfer again after the download).
        public var waitForDownload = 0
        /// Local presets in `config.json`, all wallpapers together.
        public var presets = 0
    }

    public struct MonitorEntry: Codable, Sendable, Equatable {
        /// Wallpaper Engine's key: `Monitor0`, a device path, `group_<n>`.
        public var monitor: String
        /// `MonitorN` gives N; a device path is looked up in `monitormap`.
        public var location: Int?
        /// The item shown there (`workshop:<id>`, …); nil for a path that names none.
        public var reference: String?
        public var title: String?
        /// The playlist loaded there, by name.
        public var playlist: String?
        /// The library holds what it shows after the transfer.
        public var availableAfter: Bool
    }

    public struct Selection: Codable, Sendable, Equatable {
        /// `wallpaperconfig.layout`: 0 per display, 1 stretched over all, 2 cloned (1 and 2 unconfirmed).
        public var layout: Int?
        public var entries: [MonitorEntry] = []
        /// The entry «Поставить, как было на Windows» uses on this Mac's display: `Monitor0`, else
        /// location 0, else the first.
        public var recommended: Int?
    }

    public struct Space: Codable, Sendable, Equatable {
        /// Free bytes on the library's volume now; nil when unknown.
        public var freeBytes: Int64?
        public var floorBytes: Int64
        /// What the copies that fit are expected to take.
        public var copyBytes: Int64 = 0
        public var copyCount = 0
        /// What would not fit above the floor.
        public var notFittingCount = 0
        public var notFittingBytes: Int64 = 0
    }

    public struct Config: Codable, Sendable, Equatable {
        public var path: String
        /// The Windows user whose settings are used.
        public var user: String
        public var users: [String]
        /// The `version` field as written (an integer in real files: 1, 4, 5).
        public var version: String?
        /// The file holds the filter and sort state of «Установлено»
        /// (`general.browser.filterinfo.installed`); a transfer carries it once.
        public var hasInstalledFilter = false
        /// `general.browser.viewiconsize` (small, medium, large) and `resultsperpage` (50, 100,
        /// 200) when the file holds one of those values.
        public var tileSize: String?
        public var resultsPerPage: Int?
    }

    /// The chosen paths, canonical, in the order given.
    public var roots: [String] = []
    public var places: [Place] = []
    public var config: Config?
    public var items: [Item] = []
    public var base: Base?
    public var libraryHasBase = false
    public var subscriptions = Subscriptions()
    public var playlists: [PlaylistSummary] = []
    public var settings = SettingsSummary()
    public var selection = Selection()
    public var space: Space
    public var notes: [WindowsNote] = []

    public var workshopItemCount: Int { items.filter { $0.origin == .workshop && $0.plan != .duplicate }.count }
    public var ownProjectCount: Int { items.filter { $0.origin == .own && $0.plan != .duplicate }.count }
    public var stockCount: Int { items.filter { $0.origin == .stock && $0.plan != .duplicate }.count }
    /// Items the library holds already.
    public var inLibraryCount: Int { items.filter { $0.plan == .inLibrary }.count }
    /// True when anything usable was found.
    public var foundAnything: Bool { !places.isEmpty }
}

/// What `windowsImport` did, and what it did not do and why.
public struct WindowsImportResult: Codable, Sendable, Equatable {
    public struct Copied: Codable, Sendable, Equatable {
        public var reference: String
        public var key: String
        public var action: ImportResult.Action
        public var title: String
        public var sizeBytes: Int64
        public var notes: [String]
    }

    public struct PlaylistOutcome: Codable, Sendable, Equatable {
        public var name: String
        /// False when a Driftglass playlist of that name existed (its settings were kept).
        public var created: Bool
        /// Items added to it now.
        public var added: Int
        /// Of them, Workshop items without files (wanted rows).
        public var wantedRows: Int
        /// Items that were left out.
        public var leftOut: Int
    }

    public struct SelectionEntry: Codable, Sendable, Equatable {
        public var monitor: String
        public var location: Int?
        /// The library's item shown there; nil when it names none.
        public var itemKey: String?
        /// The Driftglass playlist loaded there.
        public var playlist: String?
        /// True when the library holds the files of the item (or of at least one item of the playlist).
        public var available: Bool
    }

    /// The scan the transfer worked from.
    public var scan: WindowsScan
    public var base: ImportResult?
    public var copied: [Copied] = []
    public var wantedList: LibraryStore.WantedImportSummary?
    public var playlists: [PlaylistOutcome] = []
    /// The items whose saved settings were written from `config.json`.
    public var settingsSaved: [String] = []
    public var presetsSaved = 0
    /// What was selected per monitor, for «Поставить, как было на Windows». Never applied here.
    public var selection: [SelectionEntry] = []
    /// The entry for this Mac's display.
    public var recommendedSelection: Int?
    public var layout: Int?
    /// What of the window's state of «Установлено» was written from `config.json` now: "filter"
    /// (the filter column with the order), "tile-size", "page-size".
    public var browserCarried: [String] = []
    /// What was not done, or done only approximately, and why.
    public var skipped: [WindowsNote] = []
    public var cancelled = false

    /// True when nothing was passed over for space, failed or was cancelled.
    public var isComplete: Bool {
        !cancelled && !skipped.contains { [.doesNotFit, .failed, .cancelled].contains($0.code) }
    }
}

// MARK: - The walk

/// An item folder found in the chosen trees.
struct WindowsCandidate: Sendable {
    var origin: WindowsScan.Item.Origin
    var reference: WindowsItemReference?
    var path: String
    var folderName: String
    var title: String
    var kind: String
    var sizeBytes: Int64
    var fileCount: Int
    var entryCount: Int
    var newestChange: Double
    /// `projects/backup` (Wallpaper Engine's own backup) rather than Steam's folder.
    var fromBackup = false

    var scanReference: String { reference?.description ?? "loose:\(path)" }
    var matchKey: String { reference?.matchKey ?? "loose:" + PathTools.comparisonKey(path) }
}

/// A Wallpaper Engine folder that holds a base installation.
struct WindowsBaseCandidate: Sendable {
    var path: String
    /// Stock folders by lower-case name.
    var stock: [String: String]
}

/// What the walk of the chosen trees found, before anything is decided.
struct WindowsFindings {
    var roots: [String] = []
    var places: [WindowsScan.Place] = []
    var candidates: [WindowsCandidate] = []
    var configFiles: [String] = []
    var manifestFiles: [String] = []
    var bases: [WindowsBaseCandidate] = []
    /// Stock folders of every Wallpaper Engine folder found, by lower-case name.
    var stockFolders: [String: String] = [:]
    var notes: [WindowsNote] = []
    var foldersVisited = 0
    var limitNamed = false
    var symlinksNamed = 0
    /// Notes made by the walk, per code (only `maximumNotesPerCode` of each are kept).
    var noteCounts: [WindowsNote.Code: Int] = [:]
}

struct WindowsWalker {
    let options: WindowsTransferOptions
    let libraryRoot: String
    let gate: SteamGate
    var found = WindowsFindings()
    /// The library and the Steam folders of this Mac by device and inode: a folder the walk
    /// reaches is refused when it is one of them, whatever path led there.
    let libraryIdentity: FileIdentity?
    let steamIdentities: Set<FileIdentity>

    static let maximumNamedLinks = 50
    /// The most notes of one code the walk keeps; the rest are counted in one more note.
    static let maximumNotesPerCode = 200

    init(options: WindowsTransferOptions, libraryRoot: String, gate: SteamGate) {
        self.options = options
        self.libraryRoot = libraryRoot
        self.gate = gate
        libraryIdentity = PathTools.identity(libraryRoot)
        steamIdentities = Set((gate.roots + gate.guardedRoots).compactMap { PathTools.identity($0.path) })
    }

    static func kind(_ path: String) -> TreeEntry.Kind? { FileTree.entryKind(atPath: path) }

    static func names(_ path: String) -> [String]? {
        (try? FileManager.default.contentsOfDirectory(atPath: path))?.filter { !FileTree.ignoredNames.contains($0) }.sorted()
    }

    mutating func note(_ code: WindowsNote.Code, _ path: String?, subject: String? = nil, _ text: String) {
        let count = (found.noteCounts[code] ?? 0) + 1
        found.noteCounts[code] = count
        if count <= WindowsWalker.maximumNotesPerCode { found.notes.append(WindowsNote(code, path: path, subject: subject, text)) }
    }

    /// One note per code that had more than the walk keeps.
    mutating func namePassedOverNotes() {
        for code in WindowsNote.Code.allCases {
            guard let count = found.noteCounts[code], count > WindowsWalker.maximumNotesPerCode else { continue }
            found.notes.append(WindowsNote(code, path: nil, "and \(count - WindowsWalker.maximumNotesPerCode) more of the same kind (\(code.rawValue)), not listed one by one"))
        }
    }

    mutating func place(_ kind: WindowsScan.Place.Kind, _ path: String) {
        if !found.places.contains(where: { $0.kind == kind && $0.path == path }) { found.places.append(WindowsScan.Place(kind: kind, path: path)) }
    }

    mutating func link(_ path: String, _ what: String) {
        found.symlinksNamed += 1
        if found.symlinksNamed <= WindowsWalker.maximumNamedLinks {
            note(.symbolicLink, path, "\(what) is a symbolic link; it is not followed")
        } else if found.symlinksNamed == WindowsWalker.maximumNamedLinks + 1 {
            note(.symbolicLink, nil, "more symbolic links were passed over without being named")
        }
    }

    /// Refuses a folder that is the library or a Steam folder of this Mac, or lies inside one. A
    /// folder that holds one is walked, and the walk leaves that one out when it gets there.
    ///
    /// Paths are compared as canonical text and, as well, by device and inode (`chosen`: of the
    /// folder and every folder above it), so that another spelling of the same folder (the Data
    /// volume's `/System/Volumes/Data/…`, a mount of the same volume) is refused too.
    mutating func refused(_ path: String, chosen: Bool = false) -> Bool {
        let library = libraryIdentity
        let steam = steamIdentities
        let isLibrary: (FileIdentity?) -> Bool = { identity in identity != nil && identity == library }
        let isSteam: (FileIdentity?) -> Bool = { identity in identity.map { steam.contains($0) } ?? false }
        var identities = [PathTools.identity(path)]
        if chosen {
            var folder = path
            while folder != "/", !folder.isEmpty {
                folder = (folder as NSString).deletingLastPathComponent
                identities.append(PathTools.identity(folder))
            }
        }
        if PathTools.isInside(path, folder: libraryRoot) || identities.contains(where: isLibrary) {
            note(.insideLibrary, path, "\(path) is the library of Driftglass or inside it; not looked at")
            return true
        }
        if gate.classify(URL(fileURLWithPath: path)) != .outside || identities.contains(where: isSteam) {
            note(.insideSteam, path, "\(path) is a Steam folder of this Mac or inside one; what Steam downloaded here comes in through «Импортировать из Steam»")
            return true
        }
        return false
    }

    mutating func walk(roots: [String]) {
        // A root inside another root is looked at once.
        var accepted: [String] = []
        for root in roots {
            if let outer = accepted.first(where: { PathTools.isInside(root, folder: $0) }) {
                note(.overlapping, root, "\(root) lies inside \(outer), which was chosen too; it is looked at once")
                continue
            }
            if let inner = accepted.firstIndex(where: { PathTools.isInside($0, folder: root) }) {
                note(.overlapping, accepted[inner], "\(accepted[inner]) lies inside \(root), which was chosen too; it is looked at once")
                accepted.remove(at: inner)
            }
            accepted.append(root)
        }
        for root in accepted {
            let before = (found.places.count, found.candidates.count, found.configFiles.count, found.manifestFiles.count)
            guard !refused(root, chosen: true) else { continue }
            switch WindowsWalker.kind(root) {
            case nil:
                note(.notFound, root, "\(root) does not exist")
                continue
            case .file?:
                file(root, chosen: true)
            case .directory?:
                visit(root, depth: 0)
            case .symlink?:
                // A chosen path is canonical, so this is a broken link.
                note(.symbolicLink, root, "\(root) is a broken symbolic link")
                continue
            case .other?:
                note(.unexpectedType, root, "\(root) is neither a file nor a folder")
                continue
            }
            let after = (found.places.count, found.candidates.count, found.configFiles.count, found.manifestFiles.count)
            if before == after {
                note(.nothingRecognised, root, "nothing of Steam or Wallpaper Engine was found in \(root)")
            }
        }
        namePassedOverNotes()
    }

    /// A file found or chosen: `config.json` or the Workshop manifest; other files are ignored.
    mutating func file(_ path: String, chosen: Bool) {
        let name = WindowsLayout.lower((path as NSString).lastPathComponent)
        if name == WindowsLayout.workshopManifest {
            found.manifestFiles.append(path)
            place(.workshopManifest, path)
        } else if name == WindowsLayout.config {
            found.configFiles.append(path)
        } else if chosen {
            note(.nothingRecognised, path, "\(path) is neither config.json nor \(WindowsLayout.workshopManifest)")
        }
    }

    /// The folders of a Steam library the walk enters: below `steamapps` only what can hold
    /// Wallpaper Engine's files, so that the folders of other games (often hundreds of thousands)
    /// do not use up the walk's budget. Nil: every folder.
    static func enteredSteamFolders(name: String, parent: String) -> Set<String>? {
        switch (name, parent) {
        case (WindowsLayout.steamLibrary, _): return [WindowsLayout.workshop, WindowsLayout.common]
        case (WindowsLayout.common, WindowsLayout.steamLibrary): return [WindowsLayout.wallpaperEngine]
        case (WindowsLayout.workshop, WindowsLayout.steamLibrary): return [WindowsLayout.content, "downloads", "temp"]
        case (WindowsLayout.content, WindowsLayout.workshop): return [WindowsLayout.appFolder]
        default: return nil
        }
    }

    /// True when a `project.json` in the folder describes a wallpaper.
    static func describesWallpaper(_ folder: String) -> Bool {
        guard let project = project(folder + "/" + WindowsLayout.projectFile).project else { return false }
        return project.kind != .unknown
    }

    mutating func visit(_ folder: String, depth: Int) {
        found.foldersVisited += 1
        guard found.foldersVisited <= options.maximumFolders else {
            if !found.limitNamed {
                found.limitNamed = true
                note(.walkLimit, folder, "the walk stopped after \(options.maximumFolders) folders; choose a smaller folder")
            }
            return
        }
        guard let names = WindowsWalker.names(folder) else {
            note(.unreadable, folder, "\(folder) cannot be listed")
            return
        }
        let lowered = names.map(WindowsLayout.lower)
        let name = WindowsLayout.lower((folder as NSString).lastPathComponent)
        let parent = WindowsLayout.lower(((folder as NSString).deletingLastPathComponent as NSString).lastPathComponent)
        func has(_ wanted: String, _ kind: TreeEntry.Kind) -> Bool {
            guard let index = lowered.firstIndex(of: wanted) else { return false }
            return WindowsWalker.kind(folder + "/" + names[index]) == kind
        }

        let hasConfig = lowered.contains(WindowsLayout.config)
        let hasAssets = has(WindowsLayout.assets, .directory)
        let hasProjects = has(WindowsLayout.projects, .directory)
        let hasProjectFile = lowered.contains(WindowsLayout.projectFile)
        // A wallpaper's own folder: its project.json describes a wallpaper. A web wallpaper may
        // carry a config.json and an assets folder of its own, so this comes before the test for
        // Wallpaper Engine's folder.
        let isWallpaper = hasProjectFile && !hasProjects && name != WindowsLayout.wallpaperEngine && WindowsWalker.describesWallpaper(folder)
        if isWallpaper || (hasProjectFile && depth <= 1 && !hasProjects && name != WindowsLayout.wallpaperEngine) {
            if depth <= 1 || parent == WindowsLayout.appFolder {
                looseItem(folder, parent: parent)
            } else {
                note(.unsupported, folder, subject: (folder as NSString).lastPathComponent,
                     "\(folder) is a wallpaper that lies where this transfer does not look for items (not in projects/myprojects, projects/backup or a 431960 folder); choose it as it is to bring it")
            }
            return
        }
        // Wallpaper Engine's folder.
        if name == WindowsLayout.wallpaperEngine || (hasConfig && (hasAssets || hasProjects)) || (hasAssets && hasProjects) {
            wallpaperEngine(folder, names: names, lowered: lowered)
            return
        }
        // Parts of Wallpaper Engine's folder copied without the rest: `projects`, or one of its
        // folders of wallpapers.
        if name == WindowsLayout.projects,
           lowered.contains(where: { [WindowsLayout.ownProjects, WindowsLayout.stockProjects, WindowsLayout.backupProjects].contains($0) }) {
            place(.wallpaperEngine, folder)
            var stock: [String: String] = [:]
            projectGroups(folder, stock: &stock)
            return
        }
        if name == WindowsLayout.ownProjects || name == WindowsLayout.stockProjects || (name == WindowsLayout.backupProjects && parent == WindowsLayout.projects) {
            place(.wallpaperEngine, folder)
            var stock: [String: String] = [:]
            projectGroup(folder, group: name, stock: &stock)
            return
        }
        // Steam's folders of downloads in progress (`workshop/downloads/431960`, `workshop/temp`).
        if name == WindowsLayout.appFolder, parent == "downloads" || parent == "temp" {
            note(.notRead, folder, "Steam's folder of unfinished downloads; not used")
            return
        }
        // A folder of Workshop item folders.
        if name == WindowsLayout.appFolder {
            itemFolders(folder, names: names)
            return
        }
        if name == WindowsLayout.steamLibrary { place(.steamLibrary, folder) }
        if name == WindowsLayout.workshop, lowered.contains(WindowsLayout.workshopManifest) || has(WindowsLayout.content, .directory) {
            place(.workshopFolder, folder)
        }
        let isSteamRoot = lowered.contains(WindowsLayout.steamLibrary)
        let entered = WindowsWalker.enteredSteamFolders(name: name, parent: parent)
        for (index, entry) in names.enumerated() {
            let path = folder + "/" + entry
            let lower = lowered[index]
            switch WindowsWalker.kind(path) {
            case .file?:
                if lower == WindowsLayout.workshopManifest || lower == WindowsLayout.config { file(path, chosen: false) }
            case .symlink?:
                if lower == WindowsLayout.workshopManifest || lower == WindowsLayout.config || lower == WindowsLayout.steamLibrary
                    || lower == WindowsLayout.appFolder || lower == WindowsLayout.wallpaperEngine || lower == WindowsLayout.workshop
                    || lower == WindowsLayout.content || lower == WindowsLayout.common || lower == WindowsLayout.projects
                    || lower == WindowsLayout.ownProjects {
                    link(path, entry)
                }
            case .directory?:
                guard !entry.hasPrefix(".") else { continue }
                if let entered, !entered.contains(lower) { continue }
                if lower == "userdata" || (isSteamRoot && WindowsLayout.privateSteamFolders.contains(lower)) {
                    note(.privateFolder, path, "\(entry) of a Steam installation holds the account's private files; it is not opened")
                    continue
                }
                if lower.hasSuffix(".app") || lower.hasSuffix(".photoslibrary") { continue }
                guard depth + 1 <= options.maximumDepth else {
                    if !found.limitNamed {
                        found.limitNamed = true
                        note(.walkLimit, path, "folders deeper than \(options.maximumDepth) levels below a chosen folder are not looked at")
                    }
                    continue
                }
                guard !refused(path) else { continue }
                visit(path, depth: depth + 1)
            default:
                continue
            }
        }
    }

    mutating func wallpaperEngine(_ folder: String, names: [String], lowered: [String]) {
        place(.wallpaperEngine, folder)
        func entry(_ wanted: String) -> String? { lowered.firstIndex(of: wanted).map { folder + "/" + names[$0] } }
        if let config = entry(WindowsLayout.config) {
            switch WindowsWalker.kind(config) {
            case .file?: found.configFiles.append(config)
            case .symlink?: link(config, "config.json")
            default: note(.unexpectedType, config, "config.json is not a regular file")
            }
        }
        if let backups = entry(WindowsLayout.configBackups), WindowsWalker.kind(backups) == .directory {
            note(.notRead, backups, "config_backups holds dated copies of config.json; the current config.json is used")
        }
        if let bin = entry(WindowsLayout.bin), WindowsWalker.kind(bin) == .directory,
           let cache = WindowsWalker.names(bin)?.first(where: { WindowsLayout.lower($0) == WindowsLayout.workshopCache }) {
            note(.notRead, bin + "/" + cache, "workshopcache.json (Wallpaper Engine's cache of Workshop details) is not read")
        }
        var stock: [String: String] = [:]
        if let projects = entry(WindowsLayout.projects) {
            switch WindowsWalker.kind(projects) {
            case .symlink?: link(projects, "projects")
            case .directory?: projectGroups(projects, stock: &stock)
            default: break
            }
        }
        if let assets = entry(WindowsLayout.assets) {
            switch WindowsWalker.kind(assets) {
            case .symlink?: link(assets, "assets")
            case .directory?:
                if WindowsWalker.kind(assets + "/" + WindowsLayout.shaders) == .directory {
                    found.bases.append(WindowsBaseCandidate(path: folder, stock: stock))
                } else {
                    note(.unsupported, assets, "assets has no shaders folder; it is not a base installation")
                }
            default:
                break
            }
        }
    }

    /// The folders of wallpapers in `projects`: myprojects, defaultprojects, backup (templates
    /// are left out; anything else is named).
    mutating func projectGroups(_ projects: String, stock: inout [String: String]) {
        for group in WindowsWalker.names(projects) ?? [] {
            let path = projects + "/" + group
            let lower = WindowsLayout.lower(group)
            switch WindowsWalker.kind(path) {
            case .symlink?:
                link(path, "projects/\(group)")
                continue
            case .directory?:
                break
            default:
                continue
            }
            switch lower {
            case WindowsLayout.ownProjects, WindowsLayout.stockProjects, WindowsLayout.backupProjects:
                projectGroup(path, group: lower, stock: &stock)
            case WindowsLayout.templates:
                continue
            default:
                note(.unsupported, path, "projects/\(group) is not a folder of wallpapers this transfer knows")
            }
        }
    }

    /// One folder of wallpapers of Wallpaper Engine: `myprojects/<name>` are own projects,
    /// `defaultprojects/<name>` stock wallpapers (they come with a base installation, collected in
    /// `stock`), `backup/<id>` Workshop items.
    mutating func projectGroup(_ path: String, group lower: String, stock: inout [String: String]) {
        switch lower {
        case WindowsLayout.ownProjects:
            for name in WindowsWalker.names(path) ?? [] where !name.hasPrefix(".") {
                let itemPath = path + "/" + name
                guard WindowsLayout.isUsableFolderName(name) else { continue }
                if WindowsWalker.kind(itemPath) == .file { continue }
                item(itemPath, origin: .own, reference: .own(name))
            }
        case WindowsLayout.stockProjects:
            for name in WindowsWalker.names(path) ?? [] where !name.hasPrefix(".") {
                let itemPath = path + "/" + name
                if WindowsLayout.lower(name) == WindowsLayout.visibility {
                    note(.notRead, itemPath, "visibility.json (which stock wallpapers were hidden) is not read")
                    continue
                }
                guard WindowsLayout.isUsableFolderName(name) else { continue }
                switch WindowsWalker.kind(itemPath) {
                case .symlink?: link(itemPath, "projects/defaultprojects/\(name)")
                case .directory?:
                    if WindowsWalker.kind(itemPath + "/" + WindowsLayout.projectFile) == .file {
                        stock[WindowsLayout.lower(name)] = itemPath
                        if found.stockFolders[WindowsLayout.lower(name)] == nil { found.stockFolders[WindowsLayout.lower(name)] = itemPath }
                    } else {
                        note(.noProject, itemPath, "projects/defaultprojects/\(name) has no project.json")
                    }
                default:
                    continue
                }
            }
        case WindowsLayout.backupProjects:
            for name in WindowsWalker.names(path) ?? [] where !name.hasPrefix(".") {
                let itemPath = path + "/" + name
                if WindowsWalker.kind(itemPath) == .file { continue }
                if WindowsLayout.isWorkshopIDName(name) {
                    item(itemPath, origin: .workshop, reference: .workshop(name), fromBackup: true)
                } else {
                    note(.notAnID, itemPath, "projects/backup/\(name) is not named by a Workshop id")
                }
            }
        default:
            break
        }
    }

    mutating func itemFolders(_ folder: String, names: [String]) {
        place(.itemFolders, folder)
        for name in names where !name.hasPrefix(".") {
            let path = folder + "/" + name
            if WindowsLayout.isWorkshopIDName(name) {
                item(path, origin: .workshop, reference: .workshop(name))
            } else if WindowsWalker.kind(path) == .directory || WindowsWalker.kind(path) == .symlink {
                note(.notAnID, path, "\(name) in a folder of Workshop items is not a Workshop id")
            }
        }
    }

    /// A folder with `project.json` chosen as it is (or directly inside a chosen folder). It is an
    /// own project when it lies in `myprojects`; a Workshop item when it is named by an id and its
    /// `project.json` names the same id or it lies in a folder of Workshop items (`431960`,
    /// `backup`); otherwise a local item (a Workshop id its `project.json` names stays its link).
    mutating func looseItem(_ folder: String, parent: String) {
        let name = (folder as NSString).lastPathComponent
        if parent == WindowsLayout.ownProjects, WindowsLayout.isUsableFolderName(name) {
            // An own project chosen as it is: the same item as when its myprojects is chosen.
            if item(folder, origin: .own, reference: .own(name)) { place(.itemFolder, folder) }
            return
        }
        var reference: WindowsItemReference?
        if WindowsLayout.isWorkshopIDName(name) {
            if parent == WindowsLayout.appFolder || parent == WindowsLayout.backupProjects {
                reference = .workshop(name)
            } else if let project = WindowsWalker.project(folder + "/" + WindowsLayout.projectFile).project,
                      project.workshopID.flatMap({ WorkshopID.normalize($0) }) == name {
                reference = .workshop(name)
            }
        }
        if item(folder, origin: reference == nil ? .loose : .workshop, reference: reference) {
            place(.itemFolder, folder)
        }
    }

    /// `project.json` read with WEKit's limit, never through a link.
    static func project(_ path: String) -> (project: Project?, problem: (WindowsNote.Code, String)?) {
        do {
            let data = try WindowsFiles.read(path, limit: Project.maximumProjectBytes)
            return (try Project(data: data), nil)
        } catch let error as WindowsFiles.Failure {
            return (nil, (error.code, error.text))
        } catch {
            return (nil, (.notParsed, "project.json cannot be read: \(error)"))
        }
    }

    @discardableResult
    mutating func item(_ path: String, origin: WindowsScan.Item.Origin, reference: WindowsItemReference?, fromBackup: Bool = false) -> Bool {
        let name = (path as NSString).lastPathComponent
        switch WindowsWalker.kind(path) {
        case .symlink?:
            link(path, "the item folder \(name)")
            return false
        case .directory?:
            break
        default:
            note(.unexpectedType, path, "\(name) is not a folder")
            return false
        }
        let projectPath = path + "/" + WindowsLayout.projectFile
        switch WindowsWalker.kind(projectPath) {
        case nil:
            note(.noProject, path, "\(name) has no project.json; it is not a wallpaper")
            return false
        case .symlink?:
            link(projectPath, "project.json of \(name)")
            return false
        case .file?:
            break
        default:
            note(.unexpectedType, projectPath, "project.json of \(name) is not a regular file")
            return false
        }
        let read = WindowsWalker.project(projectPath)
        guard let project = read.project else {
            let problem = read.problem ?? (.notParsed, "project.json cannot be read")
            note(problem.0, projectPath, problem.1)
            return false
        }
        if origin == .loose, project.kind == .unknown {
            note(.notWallpaperEngine, projectPath, "\(name) has a project.json that does not describe a wallpaper")
            return false
        }
        let snapshot: TreeSnapshot
        do {
            snapshot = try FileTree.snapshot(root: path)
        } catch {
            note(.unreadable, path, "\(name) cannot be read: \(error)")
            return false
        }
        found.candidates.append(WindowsCandidate(
            origin: origin, reference: reference, path: path, folderName: name, title: project.title ?? "", kind: project.kind.rawValue,
            sizeBytes: snapshot.totalBytes, fileCount: snapshot.fileCount, entryCount: snapshot.entries.count, newestChange: snapshot.newestChange,
            fromBackup: fromBackup))
        return true
    }
}

/// Reading a file of the chosen trees: never through a link, only a regular file, with a limit.
enum WindowsFiles {
    struct Failure: Error {
        let code: WindowsNote.Code
        let text: String
    }

    static func read(_ path: String, limit: Int) throws -> Data {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ELOOP { throw Failure(code: .symbolicLink, text: "\(path) is a symbolic link; not followed") }
            throw Failure(code: .unreadable, text: "\(path) cannot be opened: \(String(cString: strerror(errno)))")
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw Failure(code: .unexpectedType, text: "\(path) is not a regular file")
        }
        guard info.st_size <= off_t(limit) else {
            throw Failure(code: .tooLarge, text: "\(path) has \(ByteCount.text(Int64(info.st_size))), more than the \(ByteCount.text(Int64(limit))) this file may have; not read")
        }
        var data = Data(count: Int(info.st_size))
        var total = 0
        while total < data.count {
            let count = data.withUnsafeMutableBytes { buffer in
                pread(descriptor, buffer.baseAddress.map { $0 + total }, buffer.count - total, off_t(total))
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw Failure(code: .unreadable, text: "\(path) cannot be read: \(String(cString: strerror(errno)))")
            }
            if count == 0 { break }
            total += count
        }
        data.count = total
        return data
    }

    static func modified(_ path: String) -> Double {
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        return Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
    }
}

// MARK: - Scan and transfer

/// Everything the scan decided, kept for the transfer.
struct WindowsPlan {
    var scan: WindowsScan
    var config: WEConfig?
    /// The candidates to copy, in order (with the base first when it is copied).
    var copyOrder: [WindowsCandidate] = []
    var base: WindowsBaseCandidate?
    var baseEstimate: Int64 = 0
    /// The chosen candidate per reference (duplicates left out), by match key.
    var chosen: [String: WindowsCandidate] = [:]
    var subscriptions: [String] = []
    /// Every reference in playlists and the selection, by match key.
    var usedReferences: [String: WindowsItemReference] = [:]
    /// The stock folders of the base that is copied, by lower-case name.
    var stockFromBase: [String: String] = [:]
}

extension LibraryStore {
    /// Looks at the chosen folders and files (read only) and says what a transfer would do.
    public func windowsScan(_ paths: [URL], options: WindowsTransferOptions = WindowsTransferOptions()) throws -> WindowsScan {
        try windowsPlan(paths, options: options).scan
    }

    /// The keys of the stock wallpapers the library holds, by lower-case folder name.
    func stockKeysByName() throws -> [String: String] {
        var result: [String: String] = [:]
        for row in try locked({ try database.query("SELECT key FROM items WHERE origin = 'stock' AND files_present = 1") }) {
            guard let key = row.string("key"), key.hasPrefix("stock-") else { continue }
            result[WindowsLayout.lower(String(key.dropFirst(6)))] = key
        }
        return result
    }

    /// The local item imported from this folder, when the library holds it.
    func localKey(sourcePath: String) throws -> String? {
        try locked {
            try database.query("SELECT key FROM items WHERE origin = 'local' AND source_path = ? AND files_present = 1 ORDER BY key LIMIT 1", [.text(sourcePath)])
                .first?.string("key")
        }
    }

    /// What a copy of `bytes` in `entries` entries from `source` takes from the free space: next
    /// to nothing when it can be cloned on the library's volume.
    func estimatedCopyBytes(source: String, bytes: Int64, entries: Int, allowClone: Bool) -> Int64 {
        let metadata = Int64(entries) * 4096
        guard allowClone, let sourceDevice = PathTools.device(of: URL(fileURLWithPath: source)), let ownDevice = PathTools.device(of: paths.root),
              sourceDevice == ownDevice,
              (try? paths.root.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning) == true else {
            return ByteCount.sum(bytes, metadata)
        }
        return metadata
    }

    func windowsPlan(_ paths: [URL], options: WindowsTransferOptions) throws -> WindowsPlan {
        guard !paths.isEmpty else { throw LibraryError.invalid("choose at least one folder or file") }
        let roots = paths.map { PathTools.canonical($0) }
        var walker = WindowsWalker(options: options, libraryRoot: PathTools.canonical(self.paths.root), gate: self.options.steamGate)
        walker.walk(roots: roots)
        var found = walker.found
        found.roots = roots
        var scan = WindowsScan(space: WindowsScan.Space(freeBytes: self.options.freeSpace(self.paths.root), floorBytes: options.floorBytes))
        scan.roots = roots
        scan.places = found.places
        var notes = found.notes
        var plan = WindowsPlan(scan: scan)

        // config.json: every candidate is read; identical copies count once; of different ones the
        // newest is used.
        var configs: [(config: WEConfig, modified: Double, digest: String)] = []
        for path in found.configFiles {
            do {
                let data = try WindowsFiles.read(path, limit: options.maximumConfigBytes)
                let digest = FileTree.hex(SHA256Digest.of(String(decoding: data, as: UTF8.self)))
                if configs.contains(where: { $0.digest == digest }) {
                    notes.append(WindowsNote(.duplicate, path: path, "\(path) is the same as another config.json that was found"))
                    continue
                }
                let json: JSONValue
                do {
                    json = try JSONValue.parse(data)
                } catch {
                    notes.append(WindowsNote(.notParsed, path: path, "\(path) is not JSON that can be read: \(error)"))
                    continue
                }
                do {
                    let config = try WEConfig.read(json, path: path, preferredUser: options.configUser)
                    configs.append((config, WindowsFiles.modified(path), digest))
                    if !scan.places.contains(where: { $0.kind == .config && $0.path == path }) { scan.places.append(WindowsScan.Place(kind: .config, path: path)) }
                } catch {
                    notes.append(WindowsNote(.notWallpaperEngine, path: path, "\(path) is not Wallpaper Engine's config.json: \(error)"))
                }
            } catch let failure as WindowsFiles.Failure {
                notes.append(WindowsNote(failure.code, path: path, failure.text))
            }
        }
        if let newest = configs.enumerated().max(by: { ($0.element.modified, -$0.offset) < ($1.element.modified, -$1.offset) })?.element {
            plan.config = newest.config
            notes += newest.config.notes
            for other in configs where other.config.path != newest.config.path {
                notes.append(WindowsNote(.anotherConfig, path: other.config.path, "another config.json, different from \(newest.config.path); only the newer one is used"))
            }
            scan.config = WindowsScan.Config(path: newest.config.path, user: newest.config.user, users: newest.config.users, version: newest.config.version,
                                             hasInstalledFilter: newest.config.installedFilter != nil, tileSize: newest.config.tileSize?.rawValue,
                                             resultsPerPage: newest.config.resultsPerPage)
        }

        // The Workshop manifests.
        var installedNotSubscribed: Set<String> = []
        var subscribedSet: Set<String> = []
        for path in found.manifestFiles {
            do {
                let data = try WindowsFiles.read(path, limit: min(options.maximumManifestBytes, VDF.maximumBytes))
                let manifest = WorkshopManifest(root: try VDF.parse(String(decoding: data, as: UTF8.self)))
                scan.subscriptions.manifests.append(path)
                for id in manifest.subscribed where subscribedSet.insert(id).inserted { plan.subscriptions.append(id) }
                for id in manifest.installedOrder where !manifest.subscribed.contains(id) { installedNotSubscribed.insert(id) }
            } catch let failure as WindowsFiles.Failure {
                notes.append(WindowsNote(failure.code, path: path, failure.text))
            } catch {
                notes.append(WindowsNote(.notParsed, path: path, "\(path) cannot be read as a Workshop manifest: \(error)"))
            }
        }
        scan.subscriptions.installedNotSubscribed = installedNotSubscribed.subtracting(subscribedSet).count

        // Duplicates: of the same item the copy that changed last is used.
        var byKey: [String: [WindowsCandidate]] = [:]
        var order: [String] = []
        for candidate in found.candidates {
            if byKey[candidate.matchKey] == nil { order.append(candidate.matchKey) }
            byKey[candidate.matchKey, default: []].append(candidate)
        }
        var duplicates: [WindowsCandidate] = []
        for key in order {
            let copies = byKey[key] ?? []
            guard let best = copies.enumerated().max(by: { ($0.element.newestChange, -$0.offset) < ($1.element.newestChange, -$1.offset) })?.element else { continue }
            plan.chosen[key] = best
            for other in copies where other.path != best.path {
                duplicates.append(other)
                notes.append(WindowsNote(.duplicate, path: other.path, subject: other.scanReference, "the same item is also at \(best.path), which changed later; that copy is used"))
            }
        }

        // The base installation.
        let libraryHasBase = FileTree.entryKind(atPath: self.paths.baseAssets.path) == .directory
        scan.libraryHasBase = libraryHasBase
        if let base = found.bases.max(by: { $0.stock.count < $1.stock.count }) {
            for other in found.bases where other.path != base.path {
                notes.append(WindowsNote(.duplicate, path: other.path, "another base installation; \(base.path) is used"))
            }
            var bytes: Int64 = 0
            var files = 0
            var entries = 0
            var parts = [base.path + "/" + WindowsLayout.assets]
            for group in WindowsWalker.names(base.path + "/" + WindowsLayout.projects) ?? [] where LibraryStore.baseProjectGroups.contains(WindowsLayout.lower(group)) {
                parts.append(base.path + "/" + WindowsLayout.projects + "/" + group)
            }
            for part in parts {
                if let snapshot = try? FileTree.snapshot(root: part) {
                    bytes = ByteCount.sum(bytes, snapshot.totalBytes)
                    files += snapshot.fileCount
                    entries += snapshot.entries.count
                }
            }
            let estimate = estimatedCopyBytes(source: base.path, bytes: bytes, entries: entries, allowClone: options.allowClone)
            scan.base = WindowsScan.Base(path: base.path, sizeBytes: bytes, fileCount: files, estimatedBytes: estimate, stockCount: base.stock.count,
                                         plan: libraryHasBase ? .inLibrary : .copy)
            if !libraryHasBase {
                plan.base = base
                plan.baseEstimate = estimate
                plan.stockFromBase = base.stock
            }
        }

        // What playlists and monitors name.
        if let config = plan.config {
            var lists = config.playlists
            lists += config.selection.compactMap(\.playlist)
            for playlist in lists {
                for item in playlist.items {
                    if let reference = WindowsLayout.reference(windowsPath: item.file).reference { plan.usedReferences[reference.matchKey] = reference }
                }
            }
            for monitor in config.selection {
                if let file = monitor.file, let reference = WindowsLayout.reference(windowsPath: file).reference { plan.usedReferences[reference.matchKey] = reference }
            }
        }

        // Each chosen candidate: in the library already, with the base, or to be copied.
        let stockKeys = try stockKeysByName()
        var items: [WindowsScan.Item] = []
        var toCopy: [(candidate: WindowsCandidate, item: Int, group: Int)] = []
        for key in order {
            guard let candidate = plan.chosen[key] else { continue }
            var libraryKey: String?
            switch candidate.reference {
            case .workshop(let id)?:
                if let held = try item(key: id), held.filesPresent { libraryKey = id }
            case .own?, nil:
                libraryKey = try localKey(sourcePath: candidate.path)
            case .stock?:
                break
            }
            let estimate = estimatedCopyBytes(source: candidate.path, bytes: candidate.sizeBytes, entries: candidate.entryCount, allowClone: options.allowClone)
            let used = plan.usedReferences[key] != nil
            let entry = WindowsScan.Item(
                reference: candidate.scanReference, origin: candidate.origin, workshopID: candidate.reference?.workshopID, folderName: candidate.folderName,
                path: candidate.path, title: candidate.title, kind: candidate.kind, sizeBytes: candidate.sizeBytes, fileCount: candidate.fileCount,
                estimatedBytes: estimate, libraryKey: libraryKey, usedByConfig: used, plan: libraryKey != nil ? .inLibrary : .copy, order: nil)
            items.append(entry)
            if libraryKey == nil {
                let group = used ? 0 : (candidate.origin == .own ? 1 : 2)
                toCopy.append((candidate, items.count - 1, group))
            }
        }
        for duplicate in duplicates {
            items.append(WindowsScan.Item(
                reference: duplicate.scanReference, origin: duplicate.origin, workshopID: duplicate.reference?.workshopID, folderName: duplicate.folderName,
                path: duplicate.path, title: duplicate.title, kind: duplicate.kind, sizeBytes: duplicate.sizeBytes, fileCount: duplicate.fileCount,
                estimatedBytes: 0, libraryKey: nil, usedByConfig: false, plan: .duplicate, order: nil))
        }
        // Stock wallpapers come with the base installation.
        for name in found.stockFolders.keys.sorted() {
            guard let path = found.stockFolders[name] else { continue }
            let projectInfo = WindowsWalker.project(path + "/" + WindowsLayout.projectFile).project
            let stockPlan: WindowsScan.Item.Plan = stockKeys[name] != nil ? .inLibrary : (plan.stockFromBase[name] != nil ? .withBase : .unusable)
            let folderName = (path as NSString).lastPathComponent
            items.append(WindowsScan.Item(
                reference: WindowsItemReference.stock(folderName).description, origin: .stock, workshopID: nil, folderName: folderName, path: path,
                title: projectInfo?.title ?? folderName, kind: projectInfo?.kind.rawValue ?? "unknown", sizeBytes: 0, fileCount: 0, estimatedBytes: 0,
                libraryKey: stockKeys[name], usedByConfig: plan.usedReferences["stock:" + name] != nil, plan: stockPlan, order: nil))
            if stockPlan == .unusable {
                notes.append(WindowsNote(.unsupported, path: path, subject: "stock:\(folderName)", "a stock wallpaper comes only with a base installation (assets/shaders), and none was found"))
            }
        }

        // The order of copying and what fits above the floor: the base first (every scene needs
        // it), then what the playlists and monitors use, then own projects, then the rest; each
        // group smallest first.
        toCopy.sort { ($0.group, $0.candidate.sizeBytes, $0.candidate.path) < ($1.group, $1.candidate.sizeBytes, $1.candidate.path) }
        var running: Int64 = 0
        func fits(_ estimate: Int64) -> Bool {
            guard let free = scan.space.freeBytes else { return true }
            return free - ByteCount.sum(running, estimate) >= options.floorBytes
        }
        if plan.base != nil, var base = scan.base {
            if fits(plan.baseEstimate) {
                running = ByteCount.sum(running, plan.baseEstimate)
                scan.space.copyBytes = running
            } else {
                base.plan = .doesNotFit
                scan.space.notFittingCount += 1
                scan.space.notFittingBytes = ByteCount.sum(scan.space.notFittingBytes, plan.baseEstimate)
                plan.stockFromBase = [:]
                for index in items.indices where items[index].plan == .withBase { items[index].plan = .unusable }
            }
            scan.base = base
        }
        var number = 0
        for entry in toCopy {
            let estimate = items[entry.item].estimatedBytes
            if fits(estimate) {
                running = ByteCount.sum(running, estimate)
                number += 1
                items[entry.item].order = number
                plan.copyOrder.append(entry.candidate)
                scan.space.copyCount += 1
            } else {
                items[entry.item].plan = .doesNotFit
                scan.space.notFittingCount += 1
                scan.space.notFittingBytes = ByteCount.sum(scan.space.notFittingBytes, estimate)
            }
        }
        scan.space.copyBytes = running
        if scan.space.freeBytes == nil {
            notes.append(WindowsNote(.unreadable, path: self.paths.root.path, "the free space of the library's volume is unknown; the copies check it one by one"))
        }

        // Subscriptions.
        let copied = Set(plan.copyOrder.compactMap { $0.reference?.workshopID })
        scan.subscriptions.count = plan.subscriptions.count
        for id in plan.subscriptions {
            if let held = try item(key: id), held.filesPresent {
                scan.subscriptions.inLibrary += 1
            } else if copied.contains(id) {
                scan.subscriptions.inChosenFolders += 1
            } else {
                scan.subscriptions.toDownload += 1
            }
        }

        // What will be in the library after the transfer.
        func availableAfter(_ reference: WindowsItemReference) throws -> Bool {
            switch reference {
            case .workshop(let id):
                if let held = try item(key: id), held.filesPresent { return true }
                return copied.contains(id)
            case .own:
                guard let candidate = plan.chosen[reference.matchKey] else { return false }
                if try localKey(sourcePath: candidate.path) != nil { return true }
                return plan.copyOrder.contains { $0.path == candidate.path }
            case .stock(let name):
                let lower = WindowsLayout.lower(name)
                return stockKeys[lower] != nil || plan.stockFromBase[lower] != nil
            }
        }
        if let config = plan.config {
            let existing = Set(try playlists().map { LibraryStore.playlistNameKey($0.name) })
            let carried = LibraryStore.windowsPlaylists(config)
            for entry in carried.lists {
                let playlist = entry.playlist
                if let note = entry.note { notes.append(note) }
                var summary = WindowsScan.PlaylistSummary(name: playlist.name, itemCount: playlist.items.count, availableAfter: 0, wantedAfter: 0,
                                                          leftOut: 0, mode: playlist.settings["mode"].stringValue,
                                                          existsInLibrary: existing.contains(LibraryStore.playlistNameKey(playlist.name)),
                                                          fromMonitor: entry.fromMonitor)
                var counted: Set<String> = []
                /// The items that are kept, in their order: true for one whose files are here.
                var kept: [Bool] = []
                for item in playlist.items {
                    guard let reference = WindowsLayout.reference(windowsPath: item.file).reference else {
                        summary.leftOut += 1
                        continue
                    }
                    // A playlist that is made now takes repeats as they are; one that exists
                    // gets each wallpaper it lacks once.
                    if !counted.insert(reference.matchKey).inserted, summary.existsInLibrary {
                        summary.leftOut += 1
                        continue
                    }
                    if try availableAfter(reference) {
                        kept.append(true)
                    } else if reference.workshopID != nil {
                        kept.append(false)
                    } else {
                        summary.leftOut += 1
                    }
                }
                // A playlist that is made now takes what `transferPlaylist` takes: the scan says
                // so before the transfer does it.
                let weekday = LibraryStore.playlistSettings(playlist).settings.mode == .weekday
                let limit = LibraryStore.windowsPlaylistLimit(weekday: weekday)
                if !summary.existsInLibrary, kept.count > limit {
                    let over = kept.count - limit
                    summary.leftOut += over
                    kept = Array(kept.prefix(limit))
                    notes.append(LibraryStore.windowsPlaylistLimitNote(name: playlist.name, weekday: weekday, limit: limit, over: over))
                }
                summary.availableAfter = kept.filter { $0 }.count
                summary.wantedAfter = kept.count - summary.availableAfter
                scan.playlists.append(summary)
            }
            for values in config.values {
                scan.settings.wallpapers += 1
                guard let reference = WindowsLayout.reference(windowsPath: values.file).reference else { continue }
                if try availableAfter(reference) {
                    scan.settings.availableAfter += 1
                } else if reference.workshopID != nil {
                    scan.settings.waitForDownload += 1
                }
            }
            scan.settings.presets = config.presets.reduce(0) { $0 + $1.presets.count }
            scan.selection.layout = config.layout
            for monitor in config.selection {
                let reference = monitor.file.flatMap { WindowsLayout.reference(windowsPath: $0).reference }
                var title: String?
                if let reference, let candidate = plan.chosen[reference.matchKey] { title = candidate.title }
                if title == nil, let id = reference?.workshopID { title = try item(key: id)?.title }
                let available = try reference.map(availableAfter) ?? false
                scan.selection.entries.append(WindowsScan.MonitorEntry(
                    monitor: monitor.monitor, location: config.location(of: monitor.monitor), reference: reference?.description,
                    title: title.flatMap { $0.isEmpty ? nil : $0 }, playlist: carried.byMonitor[monitor.monitor], availableAfter: available))
            }
            scan.selection.recommended = LibraryStore.recommendedMonitor(scan.selection.entries)
        }

        scan.items = items
        scan.notes = notes
        plan.scan = scan
        return plan
    }

    /// The monitor whose selection stands for this Mac's display: `Monitor0`, else location 0,
    /// else the first.
    static func recommendedMonitor(_ entries: [WindowsScan.MonitorEntry]) -> Int? {
        if let index = entries.firstIndex(where: { $0.monitor == "Monitor0" }) { return index }
        if let index = entries.firstIndex(where: { $0.location == 0 }) { return index }
        return entries.isEmpty ? nil : 0
    }

    /// A playlist name of Wallpaper Engine as a Driftglass name: control characters become spaces,
    /// at most 200 bytes; an empty name becomes «Плейлист с Windows».
    static func windowsPlaylistName(_ raw: String) -> String {
        windowsName(raw, fallback: "Плейлист с Windows")
    }

    /// One playlist of a `config.json` as the transfer carries it.
    struct CarriedPlaylist: Sendable, Equatable {
        /// The playlist, under the name it gets here (`windowsPlaylistName`, made distinct where
        /// the file holds two that would share it).
        var playlist: WEPlaylist
        /// The copy a monitor held, not one of the saved playlists.
        var fromMonitor: Bool
        /// Why the name is not the one in the file; nil when it is.
        var note: WindowsNote?
    }

    /// Whether two playlists of a `config.json` are carried as the same thing: the same items
    /// with their day markers and presets, and settings that come out the same here.
    static func sameWindowsPlaylist(_ left: WEPlaylist, _ right: WEPlaylist) -> Bool {
        left.items == right.items && playlistSettings(left).settings == playlistSettings(right).settings
    }

    /// `base` with `suffix` behind it, within the 200 bytes a playlist name takes.
    static func windowsName(_ base: String, suffix: String) -> String {
        var base = base
        while !base.isEmpty, base.utf8.count + suffix.utf8.count > 200 { base.removeLast() }
        return base.trimmingCharacters(in: .whitespaces) + suffix
    }

    /// How a monitor of Wallpaper Engine is named in a playlist name and in a note: its key when
    /// that is `MonitorN`, else `Monitor<location>` when `monitormap` gives one, else its place
    /// in the file.
    static func windowsMonitorLabel(_ monitor: String, location: Int?, index: Int) -> String {
        if monitor.hasPrefix("Monitor"), monitor.utf8.count <= 16, monitor.dropFirst(7).allSatisfy({ $0.isASCII && $0.isNumber }), monitor.count > 7 { return monitor }
        if let location { return "Monitor\(location)" }
        return "monitor \(index + 1)"
    }

    /// The playlists of a `config.json` as the transfer carries them, and for each monitor that
    /// had a playlist loaded the name of the one it showed. The scan and the transfer both work
    /// from this, so that they say and do the same.
    ///
    /// - The saved playlists (`general.playlists`), each under its name. Two whose names are the
    ///   same here (Driftglass ignores case; so «Вечер» and «вечер») are both carried: the later
    ///   one gets «… (2)», and a note says so.
    /// - The copy a monitor held (`selectedwallpapers.<key>.playlist`). When it is the saved
    ///   playlist of its name (the same items, markers, presets and settings), the monitor
    ///   showed that one. When it differs (a loaded playlist changed without «Сохранить»), it
    ///   is carried as a playlist of its own, «<name> (Monitor0)», so that «Поставить, как
    ///   было на Windows» plays what Windows showed, and a note says so. A copy whose name no
    ///   saved playlist has is carried under its name, as before.
    static func windowsPlaylists(_ config: WEConfig) -> (lists: [CarriedPlaylist], byMonitor: [String: String]) {
        var lists: [CarriedPlaylist] = []
        /// The playlists as they stand in the file, by the place in `lists`.
        var originals: [WEPlaylist] = []
        var taken: Set<String> = []
        /// The places in `lists` of the playlists whose name in the file comes out as this one.
        var bySourceName: [String: [Int]] = [:]
        func free(_ base: String, first: String?) -> String {
            if let first {
                let name = windowsName(base, suffix: " (\(first))")
                if !taken.contains(playlistNameKey(name)) { return name }
            }
            var number = 2
            while true {
                let name = windowsName(base, suffix: first.map { " (\($0) \(number))" } ?? " (\(number))")
                if !taken.contains(playlistNameKey(name)) { return name }
                number += 1
            }
        }
        func add(_ playlist: WEPlaylist, fromMonitor: Bool, label: String?) -> String {
            let name = windowsPlaylistName(playlist.name)
            var final = name
            var note: WindowsNote?
            if taken.contains(playlistNameKey(name)) {
                final = free(name, first: label)
                if let label {
                    note = WindowsNote(.approximated, path: config.path, subject: final,
                                       "\(label) showed its own version of the playlist \(name) (changed after it was loaded, not saved); it is carried over as the playlist \(final)")
                } else {
                    note = WindowsNote(.approximated, path: config.path, subject: final,
                                       "config.json holds more than one playlist named \(name) (Driftglass ignores the case of a name); this one is carried over as \(final)")
                }
            }
            taken.insert(playlistNameKey(final))
            var renamed = playlist
            renamed.name = final
            bySourceName[playlistNameKey(name), default: []].append(lists.count)
            lists.append(CarriedPlaylist(playlist: renamed, fromMonitor: fromMonitor, note: note))
            originals.append(playlist)
            return final
        }
        for playlist in config.playlists { _ = add(playlist, fromMonitor: false, label: nil) }
        var byMonitor: [String: String] = [:]
        for (index, monitor) in config.selection.enumerated() {
            guard let copy = monitor.playlist else { continue }
            let places = bySourceName[playlistNameKey(windowsPlaylistName(copy.name))] ?? []
            if let same = places.first(where: { sameWindowsPlaylist(originals[$0], copy) }) {
                byMonitor[monitor.monitor] = lists[same].playlist.name
            } else {
                byMonitor[monitor.monitor] = add(copy, fromMonitor: true, label: windowsMonitorLabel(monitor.monitor, location: config.location(of: monitor.monitor), index: index))
            }
        }
        return (lists, byMonitor)
    }

    /// The most entries a playlist made by the transfer takes.
    static func windowsPlaylistLimit(weekday: Bool) -> Int {
        weekday ? PlaylistSettings.weekdayLimit : Playlist.maximumEntries
    }

    /// The note for a playlist of Wallpaper Engine that holds more than is taken; the scan and
    /// the transfer say it with the same words.
    static func windowsPlaylistLimitNote(name: String, weekday: Bool, limit: Int, over: Int) -> WindowsNote {
        WindowsNote(.unsupported, subject: name, weekday
            ? "playlist \(name): a day-of-week playlist takes \(limit) wallpapers; the other \(over) are left out"
            : "playlist \(name): a playlist takes \(limit) entries; the other \(over) are left out")
    }

    /// What an empty preset name of Wallpaper Engine becomes.
    static let windowsPresetFallbackName = "Пресет с Windows"

    /// A name of Wallpaper Engine as a Driftglass name: control characters become spaces, at most
    /// 200 bytes; an empty name becomes `fallback`.
    static func windowsName(_ raw: String, fallback: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            scalars.append(scalar.value < 0x20 || scalar.value == 0x7F ? " " : scalar)
        }
        var name = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf8.count > 200 { name.removeLast() }
        return name.isEmpty ? fallback : name
    }

    // MARK: Perform

    /// Does what `windowsScan` of the same paths shows: copies, wanted list, playlists, settings.
    /// It scans again first (the files may have changed). `progress` is called on the caller's
    /// thread after each step; `shouldCancel` is asked between items, and a cancelled transfer
    /// still records the wanted list, the playlists and the settings of what was copied (they copy
    /// nothing). Never applies the selection of the monitors.
    public func windowsImport(_ paths: [URL], options: WindowsTransferOptions = WindowsTransferOptions(),
                              progress: ((WindowsTransferProgress) -> Void)? = nil,
                              shouldCancel: (() -> Bool)? = nil) throws -> WindowsImportResult {
        progress?(WindowsTransferProgress(phase: .scanning, done: 0, total: 0, current: nil, bytesDone: 0, bytesTotal: 0))
        let plan = try windowsPlan(paths, options: options)
        var result = WindowsImportResult(scan: plan.scan)
        let total = plan.copyOrder.count + (plan.base != nil && plan.scan.base?.plan == .copy ? 1 : 0)
        let bytesTotal = plan.copyOrder.reduce(plan.scan.base?.plan == .copy ? plan.baseEstimate : 0) { total, candidate in
            ByteCount.sum(total, estimatedCopyBytes(source: candidate.path, bytes: candidate.sizeBytes, entries: candidate.entryCount, allowClone: options.allowClone))
        }
        var done = 0
        var bytesDone: Int64 = 0
        func report(_ phase: WindowsTransferProgress.Phase, _ current: String?) {
            progress?(WindowsTransferProgress(phase: phase, done: done, total: total, current: current, bytesDone: bytesDone, bytesTotal: bytesTotal))
        }
        func skip(_ code: WindowsNote.Code, _ path: String?, _ subject: String?, _ text: String) {
            result.skipped.append(WindowsNote(code, path: path, subject: subject, text))
        }
        for item in plan.scan.items where item.plan == .doesNotFit {
            skip(.doesNotFit, item.path, item.reference, "\(item.title.isEmpty ? item.folderName : item.title): \(ByteCount.text(item.estimatedBytes)) would leave less than \(ByteCount.text(options.floorBytes)) free")
        }
        var importOptions = ImportOptions()
        importOptions.verification = options.verification
        importOptions.allowClone = options.allowClone
        importOptions.folderNameRule = .confirmed

        /// The copy fits when the free space, minus what it takes, stays above the floor. The free
        /// space is read before each copy; it is never taken as more than the first reading less
        /// what was copied since (a reading that lags behind the copies counts them anyway).
        let firstFree = self.options.freeSpace(self.paths.root)
        var spent: Int64 = 0
        func fitsNow(_ estimate: Int64) -> (Bool, Int64?) {
            guard var free = self.options.freeSpace(self.paths.root) else { return (true, nil) }
            if let firstFree { free = min(free, firstFree - spent) }
            return (free - estimate >= options.floorBytes, free)
        }
        var cancelled = false
        var notCopiedWorkshop: [String] = []
        var copiedKeys: [String: String] = [:]
        if let base = plan.base, plan.scan.base?.plan == .copy {
            if shouldCancel?() == true {
                cancelled = true
            } else {
                report(.base, "base installation")
                let (fits, free) = fitsNow(plan.baseEstimate)
                if !fits {
                    skip(.doesNotFit, base.path, "base", "the base installation (\(ByteCount.text(plan.baseEstimate))) would leave less than \(ByteCount.text(options.floorBytes)) free (\(ByteCount.text(free ?? 0)) free)")
                } else {
                    do {
                        result.base = try importBase(from: URL(fileURLWithPath: base.path, isDirectory: true), options: importOptions, projectGroups: LibraryStore.baseProjectGroups)
                        spent = ByteCount.sum(spent, plan.baseEstimate)
                    } catch let error as LibraryError {
                        skip(error.missingBytes != nil ? .doesNotFit : .failed, base.path, "base", "the base installation: \(error)")
                    }
                }
                done += 1
                bytesDone = ByteCount.sum(bytesDone, plan.baseEstimate)
            }
        }
        for candidate in plan.copyOrder {
            let estimate = estimatedCopyBytes(source: candidate.path, bytes: candidate.sizeBytes, entries: candidate.entryCount, allowClone: options.allowClone)
            let label = candidate.title.isEmpty ? candidate.folderName : candidate.title
            if cancelled || shouldCancel?() == true {
                cancelled = true
                skip(.cancelled, candidate.path, candidate.scanReference, "\(label): not copied, the transfer was cancelled")
                if let id = candidate.reference?.workshopID { notCopiedWorkshop.append(id) }
                continue
            }
            report(.items, label)
            defer {
                done += 1
                bytesDone = ByteCount.sum(bytesDone, estimate)
            }
            let (fits, free) = fitsNow(estimate)
            guard fits else {
                skip(.doesNotFit, candidate.path, candidate.scanReference, "\(label): \(ByteCount.text(estimate)) would leave less than \(ByteCount.text(options.floorBytes)) free (\(ByteCount.text(free ?? 0)) free)")
                if let id = candidate.reference?.workshopID { notCopiedWorkshop.append(id) }
                continue
            }
            var itemOptions = importOptions
            switch candidate.reference {
            case .workshop(let id)?: itemOptions.workshopID = id
            // A loose folder is a local item even when its project.json names a Workshop id (the
            // id stays its link): it is the owner's copy, not Steam's.
            case .own?, nil: itemOptions.asLocalItem = true
            case .stock?: break
            }
            do {
                let imported = try importItem(from: URL(fileURLWithPath: candidate.path, isDirectory: true), options: itemOptions)
                if imported.action != .unchanged { spent = ByteCount.sum(spent, estimate) }
                copiedKeys[candidate.matchKey] = imported.key
                result.copied.append(WindowsImportResult.Copied(reference: candidate.scanReference, key: imported.key, action: imported.action, title: imported.title,
                                                                sizeBytes: imported.sizeBytes, notes: imported.notes + imported.skipped))
            } catch let error as LibraryError {
                skip(error.missingBytes != nil ? .doesNotFit : .failed, candidate.path, candidate.scanReference, "\(label): \(error)")
                if let id = candidate.reference?.workshopID { notCopiedWorkshop.append(id) }
            }
        }
        result.cancelled = cancelled
        for item in plan.scan.items where item.plan == .doesNotFit {
            if let id = item.workshopID { notCopiedWorkshop.append(id) }
        }

        // The keys after the copies.
        let stockKeys = try stockKeysByName()
        func key(for reference: WindowsItemReference) throws -> (key: String?, present: Bool) {
            switch reference {
            case .workshop(let id):
                guard let held = try item(key: id) else { return (nil, false) }
                return (id, held.filesPresent)
            case .own:
                if let copied = copiedKeys[reference.matchKey] { return (copied, true) }
                if let candidate = plan.chosen[reference.matchKey], let held = try localKey(sourcePath: candidate.path) { return (held, true) }
                return (nil, false)
            case .stock(let name):
                let found = stockKeys[WindowsLayout.lower(name)]
                return (found, found != nil)
            }
        }

        // The wanted list `windows`: the subscriptions, Workshop items that were not copied, and
        // Workshop items the playlists and monitors name that the library lacks.
        report(.wantedList, nil)
        var entries: [WantedEntry] = []
        var seen: Set<String> = []
        func want(_ id: String, _ title: String?) {
            if seen.insert(id).inserted { entries.append(WantedEntry(workshopID: id, title: title)) }
        }
        let titles = Dictionary(plan.chosen.values.compactMap { candidate in candidate.reference?.workshopID.map { ($0, candidate.title) } }, uniquingKeysWith: { a, _ in a })
        for id in plan.subscriptions { want(id, titles[id]) }
        for id in notCopiedWorkshop { want(id, titles[id]) }
        for reference in plan.usedReferences.values.sorted(by: { $0.matchKey < $1.matchKey }) {
            guard let id = reference.workshopID else { continue }
            if try key(for: reference).present == false { want(id, titles[id]) }
        }
        if !entries.isEmpty {
            var source = "Windows: "
            var parts: [String] = []
            if !plan.subscriptions.isEmpty { parts.append("\(plan.subscriptions.count) subscriptions of \(WindowsLayout.workshopManifest)") }
            if entries.count > plan.subscriptions.count { parts.append("\(entries.count - plan.subscriptions.count) items of the copied folders and of config.json") }
            source += parts.joined(separator: ", ")
            result.wantedList = try saveWantedList(name: "windows", kind: .subscriptions, source: source, declaredTotal: nil, entries: entries,
                                                   append: true, markFavourites: false)
        }

        // Playlists.
        report(.playlists, nil)
        var createdPlaylists: [String: String] = [:]
        if let config = plan.config {
            // The same list the scan showed: a monitor's own version of a saved playlist and a
            // second playlist of one name are carried under names of their own, and named.
            let carried = LibraryStore.windowsPlaylists(config)
            for entry in carried.lists {
                if let note = entry.note { result.skipped.append(note) }
                let outcome = try transferPlaylist(entry.playlist, key: key, notes: &result.skipped)
                if let outcome {
                    result.playlists.append(outcome)
                    createdPlaylists[LibraryStore.playlistNameKey(entry.playlist.name)] = outcome.name
                }
            }

            // Settings and presets.
            report(.settings, nil)
            let preferredMonitor = plan.scan.selection.recommended.map { plan.scan.selection.entries[$0].monitor }
            let withSettings = try keysWithSettings()
            var savedNow: Set<String> = []
            for values in config.values {
                guard let reference = WindowsLayout.reference(windowsPath: values.file).reference else {
                    skip(.unknownReference, config.path, (values.file as NSString).lastPathComponent, "settings for \(values.file): the path names no item")
                    continue
                }
                let (itemKey, present) = try key(for: reference)
                guard let itemKey, present else {
                    if reference.workshopID != nil {
                        skip(.waitsForDownload, nil, reference.description, "the settings of \(reference) wait until it is in the library; run the transfer again then")
                    } else {
                        skip(.missingAfterTransfer, nil, reference.description, "settings of \(reference): it is not in the library")
                    }
                    continue
                }
                if withSettings.contains(itemKey) || savedNow.contains(itemKey) {
                    skip(.keptExisting, nil, itemKey, "\(itemKey) has saved settings in Driftglass already; they are kept")
                    continue
                }
                guard let declared = try declaredProperties(key: itemKey) else {
                    skip(.failed, nil, itemKey, "the project.json of \(itemKey) cannot be read; its settings are not carried over")
                    continue
                }
                let (table, others) = LibraryStore.monitorTable(values, preferred: preferredMonitor, config: config)
                guard let table else { continue }
                if !others.isEmpty {
                    skip(.unsupported, nil, itemKey, "\(itemKey): only the values of \(table.key ?? "the wallpaper") are taken; those of \(others.joined(separator: ", ")) are not (settings in Driftglass are per wallpaper)")
                }
                let converted = WindowsSettings.convert(table.values, declared: declared)
                for refusal in converted.refused {
                    skip(refusal.code, nil, "\(itemKey).\(refusal.key)", "\(itemKey): \(refusal.reason)")
                }
                guard !converted.isEmpty else { continue }
                var settings = try self.settings(key: itemKey)
                settings.properties = converted.properties
                settings.options = converted.options
                settings.volume = converted.volume
                do {
                    try saveSettings(settings)
                    savedNow.insert(itemKey)
                    result.settingsSaved.append(itemKey)
                } catch let error as LibraryError {
                    skip(.valueRefused, nil, itemKey, "\(itemKey): the settings were refused: \(error)")
                }
            }
            for group in config.presets {
                guard let reference = WindowsLayout.reference(windowsPath: group.file).reference else { continue }
                let (itemKey, present) = try key(for: reference)
                guard let itemKey, present else {
                    if !group.presets.isEmpty {
                        skip(reference.workshopID != nil ? .waitsForDownload : .missingAfterTransfer, nil, reference.description,
                             "\(group.presets.count) preset(s) of \(reference) wait until it is in the library")
                    }
                    continue
                }
                guard let declared = try declaredProperties(key: itemKey) else { continue }
                for preset in group.presets {
                    let name = LibraryStore.windowsName(preset.name, fallback: LibraryStore.windowsPresetFallbackName)
                    if try self.preset(itemKey: itemKey, name: name) != nil {
                        skip(.keptExisting, nil, "\(itemKey):\(name)", "\(itemKey) has a preset named \(name) already; it is kept")
                        continue
                    }
                    let converted = WindowsSettings.convert(preset.values, declared: declared)
                    // A preset of Wallpaper Engine carries every option of the panel: values that
                    // do not fit are named one by one, those without a counterpart and those the
                    // wallpaper does not declare once per preset.
                    for refusal in converted.refused where refusal.code == .valueRefused {
                        skip(refusal.code, nil, "\(itemKey):\(name).\(refusal.key)", "preset \(name) of \(itemKey): \(refusal.reason)")
                    }
                    let unsupported = converted.refused.filter { $0.code == .unsupported }.map { $0.key }
                    if !unsupported.isEmpty {
                        skip(.unsupported, nil, "\(itemKey):\(name)", "preset \(name) of \(itemKey): \(unsupported.joined(separator: ", ")) named, not carried over (the numbers of alignment 1 and 4 are not checked on the Windows PC yet)")
                    }
                    let undeclared = converted.refused.filter { $0.code == .notDeclared && !WindowsSettings.panelKeys.contains($0.key) }.map { $0.key }
                    if !undeclared.isEmpty {
                        skip(.notDeclared, nil, "\(itemKey):\(name)", "preset \(name) of \(itemKey): the wallpaper declares no property \(undeclared.joined(separator: ", ")); not carried over")
                    }
                    do {
                        try savePreset(itemKey: itemKey, name: name, properties: converted.properties, volume: converted.volume, options: converted.options)
                        result.presetsSaved += 1
                    } catch let error as LibraryError {
                        skip(.valueRefused, nil, "\(itemKey):\(name)", "preset \(name) of \(itemKey): \(error)")
                    }
                }
            }

            // An entry of a playlist made now may name a preset the library does not have.
            for outcome in result.playlists where outcome.created {
                for entry in try self.entries(of: .saved(outcome.name)) {
                    guard let presetName = entry.presetName, try preset(itemKey: entry.itemKey, name: presetName) == nil else { continue }
                    skip(.approximated, nil, outcome.name, "playlist \(outcome.name): entry \(entry.position) names the preset \(presetName), which \(entry.itemKey) does not have here; it plays with the saved settings until such a preset exists")
                }
            }

            // The window's state of «Установлено».
            result.browserCarried = try transferBrowserState(config, notes: &result.skipped)

            // What each monitor showed, for «Поставить, как было на Windows».
            result.layout = config.layout
            for monitor in config.selection {
                var entry = WindowsImportResult.SelectionEntry(monitor: monitor.monitor, location: config.location(of: monitor.monitor), itemKey: nil, playlist: nil, available: false)
                if let file = monitor.file, let reference = WindowsLayout.reference(windowsPath: file).reference {
                    let (itemKey, present) = try key(for: reference)
                    entry.itemKey = itemKey
                    entry.available = present
                }
                if let shown = carried.byMonitor[monitor.monitor], let name = createdPlaylists[LibraryStore.playlistNameKey(shown)], let stored = try playlist(name: name) {
                    entry.playlist = stored.name
                    entry.available = stored.presentCount > 0
                }
                result.selection.append(entry)
            }
            result.recommendedSelection = plan.scan.selection.recommended
        }
        report(.finished, nil)
        return result
    }

    /// The properties the wallpaper of `key` declares; nil when its `project.json` cannot be read.
    func declaredProperties(key: String) throws -> [UserProperty]? {
        guard let held = try item(key: key), let folder = folder(of: held) else { return nil }
        return (try? WallpaperItem.load(folder: folder))?.project.properties
    }

    /// The table of values of one wallpaper that is taken: the preferred monitor's, else
    /// `Monitor0`'s, else location 0's, else the first. Returns the other monitors that had values.
    static func monitorTable(_ values: WEWallpaperValues, preferred: String?, config: WEConfig) -> (table: WEWallpaperValues.Monitor?, others: [String]) {
        let tables = values.monitors.filter { !$0.values.isEmpty }
        guard !tables.isEmpty else { return (nil, []) }
        let chosen = tables.first(where: { $0.key != nil && $0.key == preferred })
            ?? tables.first(where: { $0.key == "Monitor0" })
            ?? tables.first(where: { $0.key.flatMap(config.location(of:)) == 0 })
            ?? tables[0]
        let others = tables.filter { $0.key != chosen.key }.compactMap(\.key)
        return (chosen, others)
    }

    /// The meta key under which the transfer records what it put into a playlist.
    static func windowsPlaylistRecordKey(_ name: String) -> String { "windows.playlist." + playlistNameKey(name) }

    /// The keys the transfer has put into the playlist `name` on earlier runs; nil when it never did.
    func windowsPlaylistRecord(_ name: String) throws -> [String]? {
        try locked {
            guard let text = try meta(LibraryStore.windowsPlaylistRecordKey(name)) else { return nil }
            return JSONText.strings(text)
        }
    }

    func setWindowsPlaylistRecord(_ name: String, keys: [String]) throws {
        try locked { try setMeta(LibraryStore.windowsPlaylistRecordKey(name), JSONText.encode(keys)) }
    }

    /// Makes or extends one Driftglass playlist from a playlist of Wallpaper Engine. Nil when none
    /// of its items is known to the library.
    ///
    /// A playlist that is made now is Wallpaper Engine's, entry for entry (schema 8): the items
    /// in their order with repeats, the preset name of an item, the day markers of the mode
    /// `daytime`, and the settings (`playlistSettings`). A playlist of that name that exists keeps
    /// its settings and its entries and gets the wallpapers it lacks, each once, at the end.
    ///
    /// What the transfer put into a playlist is recorded (`meta`, per playlist name), so that a
    /// later run never undoes the owner's changes: a playlist the transfer made and he deleted is
    /// not made again, and an item it added and he removed is not added again. Items it never
    /// added (an own project that did not fit before) are still added.
    func transferPlaylist(_ playlist: WEPlaylist, key: (WindowsItemReference) throws -> (key: String?, present: Bool),
                          notes: inout [WindowsNote]) throws -> WindowsImportResult.PlaylistOutcome? {
        let name = LibraryStore.windowsPlaylistName(playlist.name)
        let made = LibraryStore.playlistSettings(playlist)
        let byDay = made.settings.mode == .daytime
        var kept: [TransferredEntry] = []
        /// The place in Wallpaper Engine's playlist of each entry that is kept.
        var keptSource: [Int] = []
        var leftOut = 0
        var timeGiven = false
        var timeLost = false
        var timeToNext = false
        /// The time of an item that is left out goes to the entry before it: that one then ends
        /// where the left-out item ended. An item that is left out before the first entry that
        /// is kept has no entry before it: its time goes to the one after it, which begins at
        /// midnight.
        func giveTime(of item: WEPlaylist.Item, isLast: Bool) {
            guard byDay else { return }
            guard !kept.isEmpty else {
                if !isLast { timeToNext = true }
                return
            }
            if isLast {
                kept[kept.count - 1].dayEnd = nil
                timeGiven = true
            } else if let end = item.dayEnd, end > 0, end < 1 {
                kept[kept.count - 1].dayEnd = end
                timeGiven = true
            } else {
                timeLost = true
            }
        }
        for (index, item) in playlist.items.enumerated() {
            let isLast = index == playlist.items.count - 1
            let parsed = WindowsLayout.reference(windowsPath: item.file)
            guard let reference = parsed.reference else {
                leftOut += 1
                giveTime(of: item, isLast: isLast)
                notes.append(WindowsNote(.unknownReference, subject: name, "playlist \(name): \((item.file as NSString).lastPathComponent) is left out: \(parsed.reason ?? "it names no item")"))
                continue
            }
            let (itemKey, _) = try key(reference)
            guard let itemKey else {
                leftOut += 1
                giveTime(of: item, isLast: isLast)
                notes.append(WindowsNote(.missingAfterTransfer, subject: name, "playlist \(name): \(reference) is not in the library; left out"))
                continue
            }
            kept.append(TransferredEntry(key: itemKey, presetName: item.preset.map { LibraryStore.windowsName($0, fallback: LibraryStore.windowsPresetFallbackName) },
                                         dayEnd: byDay ? item.dayEnd : nil))
            keptSource.append(index)
        }
        guard !kept.isEmpty else {
            notes.append(WindowsNote(.missingAfterTransfer, subject: name, "playlist \(name): none of its \(playlist.items.count) items is known to the library; it is not made"))
            return nil
        }
        /// The keys of the entries, each once, in their order.
        func unique(_ entries: [TransferredEntry]) -> [String] {
            var seen = Set<String>()
            return entries.map(\.key).filter { seen.insert($0).inserted }
        }
        var uniqueKeys = unique(kept)
        let record = try windowsPlaylistRecord(name)
        var created = false
        var added = 0
        var newKeys: [String] = []
        if try self.playlist(name: name) == nil {
            if record != nil {
                notes.append(WindowsNote(.keptExisting, subject: name, "playlist \(name) was made by an earlier transfer and deleted since; it is not made again"))
                return nil
            }
            for text in made.notes { notes.append(WindowsNote(.approximated, subject: name, "playlist \(name): \(text)")) }
            if timeGiven {
                notes.append(WindowsNote(.approximated, subject: name, "playlist \(name): the time of the day of items that are left out goes to the wallpaper before them"))
            }
            if timeLost {
                notes.append(WindowsNote(.approximated, subject: name, "playlist \(name): an item without a day marker is left out; the wallpapers around it share its time"))
            }
            if timeToNext {
                notes.append(WindowsNote(.approximated, subject: name, "playlist \(name): its first item is left out; its time of the day, from midnight on, goes to the wallpaper after it"))
            }
            let weekday = made.settings.mode == .weekday
            let limit = LibraryStore.windowsPlaylistLimit(weekday: weekday)
            if kept.count > limit {
                let over = kept.count - limit
                leftOut += over
                kept = Array(kept.prefix(limit))
                keptSource = Array(keptSource.prefix(limit))
                notes.append(LibraryStore.windowsPlaylistLimitNote(name: name, weekday: weekday, limit: limit, over: over))
            }
            if weekday, let note = LibraryStore.weekMovedNote(name: name, itemCount: playlist.items.count, keptSource: keptSource, keys: kept.map(\.key)) {
                notes.append(note)
            }
            let stored = try createPlaylist(name: name, settings: made.settings)
            try locked { try setTransferredEntries(playlistID: stored.id, kept) }
            created = true
            added = kept.count
            // Only what went in is recorded: what did not fit was never added.
            uniqueKeys = unique(kept)
            newKeys = uniqueKeys
        } else {
            notes.append(WindowsNote(.keptExisting, subject: name, "a playlist named \(name) exists; its settings are kept and the items it lacks are added"))
            if kept.count > uniqueKeys.count {
                leftOut += kept.count - uniqueKeys.count
                notes.append(WindowsNote(.duplicate, subject: name, "playlist \(name): it exists already, so each wallpaper it lacks is added once; \(kept.count - uniqueKeys.count) repeat(s) are left out"))
            }
            var toAdd = uniqueKeys
            let before = try self.keys(inPlaylist: name)
            if let record {
                let removed = toAdd.filter { record.contains($0) && !before.contains($0) }
                if !removed.isEmpty {
                    notes.append(WindowsNote(.keptExisting, subject: name, "playlist \(name): \(removed.joined(separator: ", ")) were added by an earlier transfer and removed since; they are not added again"))
                }
                toAdd = toAdd.filter { !record.contains($0) }
            }
            let result = try addToPlaylist(.saved(name), keys: toAdd)
            added = result.added.count
            if !result.overLimit.isEmpty {
                leftOut += result.overLimit.count
                notes.append(WindowsNote(.unsupported, subject: name, "playlist \(name) is full; \(result.overLimit.count) wallpaper(s) are not added"))
                uniqueKeys.removeAll { result.overLimit.contains($0) }
            }
            newKeys = result.added.map(\.itemKey)
        }
        var recorded = record ?? []
        for key in uniqueKeys where !recorded.contains(key) { recorded.append(key) }
        try setWindowsPlaylistRecord(name, keys: recorded)
        let newWanted = try newKeys.filter { try item(key: $0)?.filesPresent != true }.count
        return WindowsImportResult.PlaylistOutcome(name: name, created: created, added: added, wantedRows: newWanted, leftOut: leftOut)
    }

    /// The note for a day-of-week playlist that loses items: the week is shared among the
    /// entries in their order (`PlaylistSettings.weekdaySpans`), so every entry behind a
    /// left-out item plays on other days than on Windows. Nil when nothing is left out.
    /// `keptSource` gives, for each entry that is kept, its place among Wallpaper Engine's
    /// `itemCount` items. Days are numbered 1 to 7 from the first day of the week. For a
    /// playlist that held more than seven items on Windows the days it had there are not known
    /// (Wallpaper Engine takes seven): the cut to seven is named by the limit note alone, and
    /// when fewer than seven remain this note says only that the week is shared anew.
    static func weekMovedNote(name: String, itemCount: Int, keptSource: [Int], keys: [String]) -> WindowsNote? {
        let lost = itemCount - keptSource.count
        guard lost > 0, !keptSource.isEmpty else { return nil }
        func days(_ span: ClosedRange<Int>) -> String {
            span.count == 1 ? "day \(span.lowerBound + 1)" : "days \(span.lowerBound + 1) to \(span.upperBound + 1)"
        }
        let here = PlaylistSettings.weekdaySpans(count: keptSource.count)
        let there = PlaylistSettings.weekdaySpans(count: itemCount)
        var text = "playlist \(name): \(lost) of its \(itemCount) items \(lost == 1 ? "is" : "are") left out, so the week is shared anew among the \(keptSource.count) that remain"
        guard there.count == itemCount, here.count == keptSource.count, keptSource.allSatisfy({ there.indices.contains($0) }) else {
            guard keptSource.count < PlaylistSettings.weekdayLimit else { return nil }
            return WindowsNote(.approximated, subject: name, text + "; the wallpapers play on other days than on Windows")
        }
        var moved: [String] = []
        for (place, source) in keptSource.enumerated() where there[source] != here[place] {
            let key = place < keys.count ? " (\(keys[place]))" : ""
            moved.append("entry \(place + 1)\(key): \(days(there[source])) on Windows, \(days(here[place])) here")
        }
        guard !moved.isEmpty else { return nil }
        text += " and \(moved.count) of them play\(moved.count == 1 ? "s" : "") on other days than on Windows (days counted from the first day of the week): " + moved.joined(separator: "; ")
        return WindowsNote(.approximated, subject: name, text)
    }

    /// The settings of a Wallpaper Engine playlist in Driftglass's terms, and what is only
    /// approximated (`NOTES.md`, "Windows files": delay in minutes, transitiontime in ms, mode,
    /// order, transition). Since schema 8 every mode has its own counterpart: `timer`, `never`
    /// (manual), `logon`, `daytime` (the day markers travel with the entries) and `dayofweek`
    /// (weekday); `beginfirst`, `playintro`, `videosequence` and `updateonpause` are carried as
    /// they are.
    static func playlistSettings(_ playlist: WEPlaylist) -> (settings: PlaylistSettings, notes: [String]) {
        let source = playlist.settings
        var notes: [String] = []
        var settings = PlaylistSettings()
        settings.order = source["order"].stringValue?.lowercased() == "sorted" ? .sequence : .shuffle
        let mode = source["mode"].stringValue?.lowercased() ?? "timer"
        let minutes = source["delay"].looseDouble ?? 60
        func timer() {
            guard minutes.isFinite, minutes >= 0.01 else {
                settings.mode = .manual
                notes.append("a delay below 0.01 minutes means no timer; it changes by hand")
                return
            }
            let seconds = (minutes * 60).rounded()
            let clamped = min(max(seconds, Double(PlaylistSettings.intervalRange.lowerBound)), Double(PlaylistSettings.intervalRange.upperBound))
            if clamped != seconds { notes.append("the delay of \(JSONValue.double(minutes).looseString ?? "") minutes is held to \(Int(clamped)) s") }
            settings.mode = .timer
            settings.intervalSeconds = Int(clamped)
        }
        if let known = PlaylistSettings.Mode(windowsName: mode) {
            if known == .timer {
                timer()
            } else {
                settings.mode = known
                // The delay plays no part in these modes; it is kept when it is one the timer
                // takes, so that switching to «По таймеру» finds it.
                let seconds = (minutes * 60).rounded()
                if minutes.isFinite, seconds >= Double(PlaylistSettings.intervalRange.lowerBound), seconds <= Double(PlaylistSettings.intervalRange.upperBound) {
                    settings.intervalSeconds = Int(seconds)
                } else {
                    settings.intervalSeconds = PlaylistSettings.windowsDefaults.intervalSeconds
                }
            }
        } else {
            timer()
            notes.append("the mode \(mode.prefix(40)) is not known; taken as a timer")
        }
        switch source["transition"] {
        case .bool(let on):
            settings.transition = on ? .fade : .none
        case .string(let text):
            switch text.lowercased() {
            case "none", "-1", "-2", "": settings.transition = .none
            case "0", "18": settings.transition = .fade
            case "random", "-3":
                settings.transition = .fade
                notes.append("a random transition becomes a fade")
            default:
                if Int(text) != nil {
                    settings.transition = .fade
                    notes.append("transition effect \(text.prefix(8)) becomes a fade")
                } else {
                    settings.transition = .none
                    notes.append("the transition \(text.prefix(40)) is not known; none")
                }
            }
        case .int(let number):
            settings.transition = number >= 0 ? .fade : .none
        default:
            settings.transition = .none
        }
        if let milliseconds = source["transitiontime"].looseDouble, milliseconds.isFinite {
            let seconds = milliseconds / 1000
            let clamped = min(max(seconds, PlaylistSettings.transitionRange.lowerBound), PlaylistSettings.transitionRange.upperBound)
            // The number is printed as text: `Int(_:)` of a Double outside Int's range is a trap.
            if abs(clamped - seconds) > 0.0001 { notes.append("a transition of \(JSONValue.double(milliseconds).looseString ?? "") ms is held to \(clamped) s") }
            settings.transitionSeconds = clamped
        }
        settings.beginFirst = source["beginfirst"].looseBool ?? false
        settings.intro = source["playintro"].looseBool ?? false
        settings.changeOnVideoEnd = source["videosequence"].looseBool ?? false
        settings.changeWhilePaused = source["updateonpause"].looseBool ?? false
        if (try? settings.validated()) == nil {
            settings = PlaylistSettings()
            notes.append("the settings could not be carried over; Driftglass's defaults are used")
        }
        return (settings, notes)
    }

    /// Carries the state of «Установлено» once: the filter column with its order, the tile size
    /// and the page size. Each is written only while the library still has its default (what he
    /// set here is kept), and only by the first transfer that finds it (`meta`
    /// `windows.browser.carried`), so that a later run never undoes a change he made here.
    /// Returns what was written: "filter", "tile-size", "page-size".
    func transferBrowserState(_ config: WEConfig, notes: inout [WindowsNote]) throws -> [String] {
        try locked {
            let recordKey = "windows.browser.carried"
            var carried = Set(JSONText.strings(try meta(recordKey)))
            var written: [String] = []
            func keep(_ what: String, _ subject: String) {
                notes.append(WindowsNote(.keptExisting, path: config.path, subject: subject, "\(what) of «Установлено» was set in Driftglass already; it is kept"))
            }
            if let object = config.installedFilter, !carried.contains("filter") {
                let windows = InstalledFilter(object: object).clearingUtilityTags()
                let here = try installedFilter()
                if here == InstalledFilter() {
                    if windows != here {
                        try setInstalledFilter(windows)
                        written.append("filter")
                    }
                } else if here != windows {
                    keep("the filter state", "filterinfo.installed")
                }
                carried.insert("filter")
            }
            if let size = config.tileSize, !carried.contains("tile-size") {
                let here = try tileSize()
                if here == .medium {
                    if size != here {
                        try setTileSize(size)
                        written.append("tile-size")
                    }
                } else if here != size {
                    keep("the tile size", "viewiconsize")
                }
                carried.insert("tile-size")
            }
            if let count = config.resultsPerPage, !carried.contains("page-size") {
                let here = try resultsPerPage()
                if here == InstalledPageSize.standard {
                    if count != here {
                        try setResultsPerPage(count)
                        written.append("page-size")
                    }
                } else if here != count {
                    keep("the page size", "resultsperpage")
                }
                carried.insert("page-size")
            }
            try setMeta(recordKey, JSONText.encode(carried.sorted()))
            return written
        }
    }
}

/// One entry of a playlist as the Windows transfer writes it.
struct TransferredEntry: Sendable, Equatable {
    var key: String
    var presetName: String?
    var dayEnd: Double?
}
