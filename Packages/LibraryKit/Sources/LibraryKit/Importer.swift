import CryptoKit
import Foundation
import WEKit

public struct ImportOptions: Sendable {
    public enum Verification: String, Sendable, Codable {
        /// Every file of our copy is compared with the source by SHA-256, and the hashes are recorded.
        case full
        /// Names, kinds and sizes are compared. Enough for clones; chosen by the caller for speed.
        case quick
    }

    /// The Workshop id, when the caller knows it (the Steam bridge does, from the folder).
    public var workshopID: String?
    public var verification: Verification = .full
    /// False forces a byte-for-byte copy even where a clone would work.
    public var allowClone = true
    /// Import again although the source looks the same as at the last import.
    public var force = false
    /// How long to wait for another process that is importing into the same library.
    public var lockTimeout: Double = 120
    /// Whether the name of the folder alone makes an item a Workshop item.
    public var folderNameRule: FolderNameRule = .trusted

    public enum FolderNameRule: String, Sendable, Codable {
        /// A folder named `<digits>` or `item_<digits>` is that Workshop item. The rule of
        /// `driftglass-library import`, where `--workshop-id` and the notes of the result are at hand.
        case trusted
        /// The name counts only when something else agrees: `project.json` names the same
        /// `workshopid`, or the folder lies where Steam keeps downloads
        /// (`…/workshop/content/431960/<id>`, `…/content/app_431960/item_<id>`). Otherwise the
        /// folder is a local item. For sources a person picks in a window: a personal folder named
        /// `2024` must not become Workshop item 2024.
        case confirmed
    }
    /// The folder becomes a local item whatever its name or its `project.json` says; a Workshop id
    /// that `project.json` names is kept as the item's link for search and metadata. The same
    /// folder imported again keeps its key. Used for the owner's own projects of Wallpaper
    /// Engine (`projects/myprojects`), which exist only on his Windows PC (increment 9).
    public var asLocalItem = false
    /// Runs after the files were copied and before they are compared with the source. For tests.
    var afterCopy: (@Sendable () -> Void)?

    public init() {}
}

public struct ImportResult: Codable, Sendable, Equatable {
    public enum Action: String, Codable, Sendable {
        case imported, replaced
        /// The source is the same as at the last import; nothing was copied.
        case unchanged
    }

    /// The item key, or `base` for the base installation.
    public var key: String
    public var action: Action
    public var kind: String
    public var title: String
    public var fileCount: Int
    public var sizeBytes: Int64
    public var clonedFiles: Int
    public var copiedFiles: Int
    /// What was left out and why (links that lead out of the item, special files, folders of the
    /// base installation that the library does not need).
    public var skipped: [String]
    public var verification: ImportOptions.Verification
    /// For the base installation: how many stock wallpapers were registered.
    public var stockItems: Int?
    /// What the owner should know about the import (for example why an item got its own key).
    public var notes: [String] = []
}

public struct VerifyReport: Codable, Sendable, Equatable {
    public var key: String
    public var ok: Bool
    public var checkedFiles: Int
    /// `full` when contents were hashed, `sizes` when only names and sizes could be compared.
    public var mode: String
    public var problems: [String]
}

public struct RescanSummary: Codable, Sendable, Equatable {
    public var checked = 0
    public var updated = 0
    /// Items whose folder is gone; their rows stay and are marked as missing.
    public var nowMissing: [String] = []
    /// Folders found in `items/` without a row; they were registered.
    public var adopted: [String] = []
    public var stockItems = 0
    public var problems: [String] = []
}

extension LibraryStore {
    static let baseOwner = "@base"
    static let baseKey = "base"

    // MARK: Plan

    struct CopyPlan {
        var directories: [String] = []
        var files: [(relative: String, source: String, size: Int64)] = []
        var links: [(relative: String, target: String)] = []
        var skipped: [String] = []
        var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    }

    struct FileRecord {
        var path: String
        var size: Int64
        var sha256: String?
    }

    /// True when a relative link text, read at `linkPath`, never climbs above the root.
    static func linkStaysInside(linkPath: String, target: String) -> Bool {
        guard !target.isEmpty, !target.hasPrefix("/") else { return false }
        var stack = linkPath.split(separator: "/").dropLast().map(String.init)
        for component in target.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if stack.isEmpty { return false }
                stack.removeLast()
            } else {
                stack.append(String(component))
            }
        }
        return true
    }

    /// Decides what to do with every entry of the source. `root` must be canonical.
    ///
    /// Symbolic links: a link that resolves to a place outside the item is not copied and not
    /// followed. A relative link that stays inside is recreated as it is. A link with an absolute
    /// text that resolves to a file inside the item is replaced by a copy of that file.
    static func copyPlan(root: String, prefix: String, snapshot: TreeSnapshot) -> CopyPlan {
        var plan = CopyPlan()
        for entry in snapshot.entries {
            let relative = prefix.isEmpty ? entry.path : prefix + "/" + entry.path
            let absolute = root + "/" + entry.path
            switch entry.kind {
            case .directory:
                plan.directories.append(relative)
            case .file:
                plan.files.append((relative, absolute, entry.size))
            case .other:
                plan.skipped.append("\(relative): not a regular file; not copied")
            case .symlink:
                guard let target = entry.linkTarget, let real = PathTools.realPath(absolute) else {
                    plan.skipped.append("\(relative): a broken link; not copied")
                    continue
                }
                guard real.hasPrefix(root + "/") else {
                    plan.skipped.append("\(relative): a link that leads out of the item; not copied")
                    continue
                }
                if linkStaysInside(linkPath: entry.path, target: target) {
                    plan.links.append((relative, target))
                } else {
                    var info = stat()
                    if lstat(real, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG {
                        plan.files.append((relative, real, Int64(info.st_size)))
                    } else {
                        plan.skipped.append("\(relative): a link to a folder by an absolute path; not copied")
                    }
                }
            }
        }
        return plan
    }

    // MARK: Space, lock, staging

    func requireSpace(for bytes: Int64) throws {
        guard let free = options.freeSpace(paths.root) else {
            throw LibraryError.io("cannot find out how much space is free at \(paths.root.path)")
        }
        if free - bytes < options.minimumFreeBytes {
            throw LibraryError.insufficientSpace(needed: bytes, free: free, floor: options.minimumFreeBytes)
        }
    }

    /// What an import is expected to take: next to nothing when the files can be cloned.
    func expectedBytes(plan: CopyPlan, sourceRoot: String, allowClone: Bool) -> Int64 {
        let metadata = Int64(plan.files.count + plan.directories.count + plan.links.count) * 4096
        guard allowClone,
              let sourceDevice = PathTools.device(of: URL(fileURLWithPath: sourceRoot)),
              let ownDevice = PathTools.device(of: paths.root), sourceDevice == ownDevice,
              (try? paths.root.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning) == true else {
            return plan.totalBytes + metadata
        }
        return metadata
    }

    func withImportLock<T>(timeout: Double, _ body: () throws -> T) throws -> T {
        let descriptor = open(paths.lockFile.path, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0 else { throw PathTools.posixError("cannot open", paths.lockFile.path) }
        defer { close(descriptor) }
        var waited = 0.0
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { throw PathTools.posixError("cannot lock", paths.lockFile.path) }
            if waited >= timeout { throw LibraryError.busy("another process is importing into \(paths.root.path)") }
            usleep(200_000)
            waited += 0.2
        }
        defer { flock(descriptor, LOCK_UN) }
        fileWork.enter()
        defer { fileWork.leave() }
        return try body()
    }

    static let stagingPrefix = ".staging-"
    /// An item folder on its way out: `remove` renames the folder to this name first, so that a
    /// removal that fails halfway never leaves half an item under the item's own name.
    static let trashPrefix = ".trash-"

    func stagingPath(in folder: URL) -> String {
        folder.appendingPathComponent("\(LibraryStore.stagingPrefix)\(getpid())-\(UUID().uuidString.prefix(8).lowercased())").path
    }

    /// Removes staging and trash folders left by a process that no longer exists. Returns their
    /// names (relative to the library root).
    @discardableResult
    func removeStaleStaging() -> [String] {
        var removed: [String] = []
        for (folder, shown) in [(paths.items, "items/"), (paths.root, "")] {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names.sorted() {
                guard let prefix = [LibraryStore.stagingPrefix, LibraryStore.trashPrefix].first(where: { name.hasPrefix($0) }) else { continue }
                let rest = name.dropFirst(prefix.count)
                guard let pid = Int32(rest.prefix(while: { $0.isNumber })), pid > 0, pid != getpid() else { continue }
                if kill(pid, 0) != 0, errno == ESRCH {
                    if (try? FileTree.removeTree(folder.appendingPathComponent(name).path)) != nil { removed.append(shown + name) }
                }
            }
        }
        return removed
    }

    // MARK: Copy and verify

    func copy(plan: CopyPlan, to staging: String, allowClone: Bool) throws -> (cloned: Int, copied: Int) {
        guard mkdir(staging, 0o755) == 0 else { throw PathTools.posixError("cannot create", staging) }
        for directory in plan.directories {
            let path = staging + "/" + directory
            guard mkdir(path, 0o755) == 0 else { throw PathTools.posixError("cannot create", path) }
        }
        var cloned = 0
        var copied = 0
        for file in plan.files {
            let method = try FileTree.copyFile(from: file.source, to: staging + "/" + file.relative, allowClone: allowClone) { size in
                try requireSpace(for: size)
            }
            if method == .cloned { cloned += 1 } else { copied += 1 }
        }
        for link in plan.links {
            let path = staging + "/" + link.relative
            guard symlink(link.target, path) == 0 else { throw PathTools.posixError("cannot create the link", path) }
        }
        return (cloned, copied)
    }

    /// Compares our copy with the plan and with the source files.
    func verifyCopy(plan: CopyPlan, staging: String, mode: ImportOptions.Verification) throws -> [FileRecord] {
        var records: [FileRecord] = []
        for file in plan.files {
            let path = staging + "/" + file.relative
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                throw LibraryError.verificationFailed("\(file.relative) is missing in the copy")
            }
            guard Int64(info.st_size) == file.size else {
                throw LibraryError.verificationFailed("\(file.relative) has \(info.st_size) bytes in the copy, \(file.size) in the source")
            }
            var hash: String?
            if mode == .full {
                let ours = try FileTree.sha256(ofFile: path)
                let theirs = try FileTree.sha256(ofFile: file.source)
                guard ours == theirs else {
                    throw LibraryError.verificationFailed("\(file.relative) differs from the source")
                }
                hash = ours
            }
            records.append(FileRecord(path: file.relative, size: file.size, sha256: hash))
        }
        for link in plan.links {
            guard FileTree.readLink(staging + "/" + link.relative) == link.target else {
                throw LibraryError.verificationFailed("the link \(link.relative) was not recreated")
            }
        }
        let copySnapshot = try FileTree.snapshot(root: staging)
        let expected = plan.files.count + plan.links.count + plan.directories.count
        guard copySnapshot.entries.count == expected else {
            throw LibraryError.verificationFailed("the copy has \(copySnapshot.entries.count) entries, \(expected) were expected")
        }
        return records.sorted { $0.path < $1.path }
    }

    static func fingerprint(of records: [FileRecord]) -> String {
        var text = ""
        let full = !records.contains { $0.sha256 == nil }
        for record in records {
            text += "\(record.path)\u{0}\(record.size)\u{0}\(full ? record.sha256 ?? "" : "")\n"
        }
        return (full ? "sha256:" : "sizes:") + FileTree.hex(SHA256Digest.of(text))
    }

    /// Puts the staged folder in its place. An existing folder is exchanged in one step and then
    /// removed, so there is never a moment without a complete copy.
    func install(staging: String, at final: String) throws -> Bool {
        if FileTree.entryKind(atPath: final) == nil {
            guard rename(staging, final) == 0 else { throw PathTools.posixError("cannot move the copy to", final) }
            return false
        }
        guard renamex_np(staging, final, UInt32(RENAME_SWAP)) == 0 else {
            throw PathTools.posixError("cannot exchange the copy with", final)
        }
        try? FileTree.removeTree(staging)
        return true
    }

    func writeFileRecords(owner: String, records: [FileRecord]) throws {
        try database.run("DELETE FROM files WHERE owner = ?", [.text(owner)])
        for record in records {
            try database.run("INSERT INTO files(owner, path, size, sha256) VALUES(?, ?, ?, ?)",
                             [.text(owner), .text(record.path), .integer(record.size), .optional(record.sha256)])
        }
    }

    // MARK: Summary

    /// Reads the item with WEKit and keeps the part of the scan that the library shows.
    func summarize(folder: URL) -> (item: WallpaperItem?, summary: ScanSummary) {
        let loaded: WallpaperItem
        do {
            loaded = try WallpaperItem.load(folder: folder)
        } catch {
            let summary = ScanSummary(kind: "unknown", payload: "missing: project.json could not be read", payloadPresent: false, propertyCount: 0,
                                      supportsAudioProcessing: false, scene: nil, issueCount: 1, issues: ["\(error)"], scanError: "\(error)")
            return (nil, summary)
        }
        let payload: String
        var present = true
        switch loaded.payload {
        case .scenePackage(let url, let sceneFile): payload = "scene package \(url.lastPathComponent) (\(sceneFile))"
        case .looseScene(let url): payload = "loose scene \(url.lastPathComponent)"
        case .video(let url): payload = "video \(url.lastPathComponent)"
        case .web(let url): payload = "web page \(url.lastPathComponent)"
        case .application(let url):
            payload = "application \(url?.lastPathComponent ?? "(no file)")"
            present = url != nil
        case .preset(let dependency): payload = "preset for \(dependency ?? "an unnamed item")"
        case .missing(let why):
            payload = "missing: \(why)"
            present = false
        }
        var issues = loaded.issues
        var summary = ScanSummary(kind: loaded.kind.rawValue, payload: payload, payloadPresent: present,
                                  propertyCount: loaded.project.properties.count,
                                  supportsAudioProcessing: loaded.project.supportsAudioProcessing,
                                  scene: nil, issueCount: 0, issues: [], scanError: nil)
        if loaded.kind == .scene {
            let assets = FileTree.entryKind(atPath: paths.baseAssets.path) == .directory ? paths.baseAssets : nil
            do {
                let scan = try SceneScan.scan(path: folder, assetsRoot: assets)
                var scene = ScanSummary.Scene()
                scene.sceneFile = scan.sceneFile
                scene.sceneVersion = scan.sceneVersion
                scene.objectCount = scan.objectCount
                scene.objectKinds = scan.objectKinds
                scene.shaderCount = scan.shaders.count
                scene.uninspectedShaderCount = scan.uninspectedShaderCount
                scene.effectCount = scan.effects.count
                scene.textureCount = scan.textures.count
                scene.textureFormats = scan.textures.formats
                scene.textureFailureCount = scan.textures.failures.count
                scene.videoTextureCount = scan.textures.videos
                scene.scriptCount = scan.scriptCount
                scene.userBindingCount = scan.userBindingCount
                scene.hasParticles = scan.hasParticles
                scene.hasPuppets = scan.hasPuppets
                scene.hasTextLayers = scan.hasTextLayers
                scene.has3DModels = scan.has3DModels
                scene.hasSound = scan.hasSound
                scene.hasAudioResponse = scan.hasAudioResponse
                scene.unresolvedReferenceCount = scan.unresolvedReferences.count
                scene.unresolvedReferences = Array(scan.unresolvedReferences.prefix(20))
                scene.packageBytes = Int64(scan.packages.reduce(0) { $0 + $1.payloadBytes })
                scene.scannedWithAssets = assets != nil
                summary.scene = scene
                issues += scan.issues
            } catch {
                summary.scanError = "\(error)"
                issues.append("scan: \(error)")
            }
        }
        summary.issueCount = issues.count
        summary.issues = Array(issues.prefix(20))
        return (loaded, summary)
    }

    /// Writes the row of an item whose files are in the library. Favourites, collections,
    /// settings and the date the item was first added are kept.
    func writeItemRow(key: String, origin: ItemOrigin, workshopID: String?, relativePath: String,
                      loaded: WallpaperItem?, summary: ScanSummary, sizeBytes: Int64, fileCount: Int,
                      fingerprint: String?, sourcePath: String?, sourceDigest: String?,
                      records: [FileRecord]?, markImported: Bool) throws {
        let moment = nowSeconds
        let existing = try database.query("SELECT title, tags, content_rating, fingerprint, source_path, source_digest, imported_at FROM items WHERE key = ?", [.text(key)]).first
        let metadata = try workshopID.flatMap { try database.query("SELECT * FROM workshop_metadata WHERE workshop_id = ?", [.text($0)]).first.map(LibraryStore.details(from:)) }
        let project = loaded?.project
        func firstNonEmpty(_ candidates: [String?]) -> String {
            for candidate in candidates { if let candidate, !candidate.isEmpty { return candidate } }
            return ""
        }
        let title = firstNonEmpty([project?.title, existing?.string("title"), metadata?.title])
        var tags = project?.tags ?? []
        if tags.isEmpty { tags = metadata?.tags ?? [] }
        if tags.isEmpty { tags = JSONText.strings(existing?.string("tags")) }
        let rating = project?.contentRating ?? metadata?.contentRating ?? existing?.string("content_rating")
        let preview: String? = loaded?.previewURL != nil ? project?.preview : nil
        try database.run("""
            INSERT INTO items(key, origin, workshop_id, kind, title, description, tags, content_rating, payload_file, preview_path, dependency,
                relative_path, files_present, size_bytes, file_count, fingerprint, source_path, source_digest, scan_summary, issues,
                added_at, imported_at, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET origin = excluded.origin, workshop_id = excluded.workshop_id, kind = excluded.kind,
                title = excluded.title, description = excluded.description, tags = excluded.tags, content_rating = excluded.content_rating,
                payload_file = excluded.payload_file, preview_path = excluded.preview_path, dependency = excluded.dependency,
                relative_path = excluded.relative_path, files_present = 1, size_bytes = excluded.size_bytes, file_count = excluded.file_count,
                fingerprint = excluded.fingerprint, source_path = excluded.source_path, source_digest = excluded.source_digest,
                scan_summary = excluded.scan_summary, issues = excluded.issues, imported_at = excluded.imported_at, updated_at = excluded.updated_at
            """, [
                .text(key), .text(origin.rawValue), .optional(workshopID), .text(summary.kind), .text(title),
                .text(project?.description ?? ""), .text(JSONText.encode(tags)), .optional(rating), .optional(project?.file),
                .optional(preview), .optional(project?.dependency), .text(relativePath), .integer(sizeBytes), .int(fileCount),
                .optional(fingerprint ?? existing?.string("fingerprint")),
                .optional(sourcePath ?? existing?.string("source_path")),
                .optional(sourceDigest ?? existing?.string("source_digest")),
                .text(JSONText.encode(summary)), .text(JSONText.encode(summary.issues)),
                .integer(moment), .optional(markImported ? moment : existing?.int("imported_at")), .integer(moment),
            ])
        try replaceTags(key: key, tags: tags)
        if let records { try writeFileRecords(owner: key, records: records) }
        try reindex(key: key)
    }

    // MARK: Import an item

    func guardSource(_ canonicalPath: String) throws {
        if PathTools.isInside(canonicalPath, folder: PathTools.canonical(paths.root)) {
            throw LibraryError.invalid("\(canonicalPath) is inside the library itself")
        }
        if PathTools.isInside(PathTools.canonical(paths.root), folder: canonicalPath) {
            throw LibraryError.invalid("\(canonicalPath) holds the library itself")
        }
        // A folder that holds a Steam folder would copy Steam's own files (token files among
        // them) into the library, past the allow-list.
        if let steam = options.steamGate.steamFolder(inside: URL(fileURLWithPath: canonicalPath)) {
            throw LibraryError.steamAccessDenied("\(canonicalPath) holds the Steam folder \(steam.path); name the item folder itself")
        }
        switch options.steamGate.classify(URL(fileURLWithPath: canonicalPath)) {
        case .outside:
            break
        case .allowed(let location):
            guard location.isContentEntry || location.isRowInstallFolder else {
                throw LibraryError.steamAccessDenied("\(canonicalPath) is not an item or depot folder of app \(SteamGate.appID)")
            }
        case .denied(let why):
            throw LibraryError.steamAccessDenied(why)
        }
    }

    struct DecidedKey {
        var key: String
        var origin: ItemOrigin
        var workshopID: String?
        var note: String?
    }

    /// True when the folder lies where the Steam client (or SteamCMD, or a copy of a Steam library
    /// on another disk) keeps the downloads of app 431960: `…/content/431960/<id>` or
    /// `…/app_431960/item_<id>`.
    static func liesInDownloadLayout(_ source: String) -> Bool {
        let parts = source.split(separator: "/").map { $0.lowercased() }
        guard parts.count >= 3, let name = parts.last else { return false }
        let parent = parts[parts.count - 2]
        if name.hasPrefix("item_") { return parent == "app_\(SteamGate.appID)" }
        return parent == SteamGate.appID && parts[parts.count - 3] == "content"
    }

    /// The key of a manual import: `--workshop-id`, else a folder named `<id>` or `item_<id>`,
    /// else `workshopid` in `project.json`. The last one is only a hint: when the library already
    /// holds that Workshop item from another folder (Steam's copy, say), this folder is an edited
    /// or second copy and becomes a local item of its own instead of replacing the other one.
    ///
    /// With the rule `confirmed` the name of the folder is not enough on its own: `project.json`
    /// must name the same id, or the folder must lie in a download layout of Steam. A folder that
    /// fails that is a local item, and the result says so.
    func decideKey(source: String, project: Project, explicit: String?, nameRule: ImportOptions.FolderNameRule = .trusted) throws -> DecidedKey {
        if let explicit {
            guard let id = WorkshopID.normalize(explicit) else { throw LibraryError.invalid("\(explicit) is not a Workshop id") }
            return DecidedKey(key: id, origin: .workshop, workshopID: id)
        }
        let name = (source as NSString).lastPathComponent
        let projectID = project.workshopID.flatMap({ WorkshopID.normalize($0) })
        var named: String?
        if let id = WorkshopID.normalize(name), id == name {
            named = id
        } else if name.hasPrefix("item_"), let id = WorkshopID.normalize(String(name.dropFirst(5))) {
            named = id
        }
        var unconfirmed: String?
        if let named {
            var confirmed = nameRule == .trusted || projectID == named || LibraryStore.liesInDownloadLayout(source)
            if !confirmed, case .allowed(let location) = options.steamGate.classify(URL(fileURLWithPath: source)), location.isContentEntry {
                confirmed = true
            }
            if confirmed { return DecidedKey(key: named, origin: .workshop, workshopID: named) }
            unconfirmed = "the folder is named \(name), but its project.json does not name Workshop item \(named) and it does not lie in a Steam download folder; imported as a local item (--workshop-id \(named) imports it as that Workshop item)"
        }
        let localKey = try database.query("SELECT key FROM items WHERE origin = 'local' AND source_path = ?", [.text(source)]).first?.string("key")
        if let id = projectID {
            if let localKey { return DecidedKey(key: localKey, origin: .local, workshopID: id, note: unconfirmed) }
            if let holder = try database.query("SELECT files_present, source_path FROM items WHERE key = ?", [.text(id)]).first,
               holder.bool("files_present"), holder.string("source_path") != source {
                let other = holder.string("source_path") ?? "another folder"
                return DecidedKey(key: ItemKey.local(), origin: .local, workshopID: id,
                                  note: "project.json names Workshop item \(id), which the library already holds from \(other); imported as a separate local item (--workshop-id \(id) would replace that copy)")
            }
            return DecidedKey(key: id, origin: .workshop, workshopID: id)
        }
        if let localKey { return DecidedKey(key: localKey, origin: .local, workshopID: nil, note: unconfirmed) }
        return DecidedKey(key: ItemKey.local(), origin: .local, workshopID: nil, note: unconfirmed)
    }

    /// Imports an item folder (a folder with `project.json`) by copying it into `items/<key>/`.
    ///
    /// The source is only read. The copy is made beside its final place, compared with the source,
    /// and moved in with one rename; an item that is already in the library is exchanged in one
    /// step. If the source changes while it is copied, nothing is imported and the call throws
    /// `sourceChanged`.
    @discardableResult
    public func importItem(from source: URL, options importOptions: ImportOptions = ImportOptions()) throws -> ImportResult {
        try locked {
            let root = PathTools.canonical(source)
            try guardSource(root)
            guard let entry = FileTree.entryKind(atPath: root) else { throw LibraryError.notFound("\(root) does not exist") }
            guard entry == .directory else { throw LibraryError.invalid("\(root) is not a folder") }
            guard FileTree.entryKind(atPath: root + "/project.json") == .file else {
                throw LibraryError.invalid("\(root) is not a wallpaper item: it has no project.json")
            }
            let sourceItem: WallpaperItem
            do {
                sourceItem = try WallpaperItem.load(folder: URL(fileURLWithPath: root, isDirectory: true))
            } catch {
                throw LibraryError.invalid("\(root) is not a usable wallpaper item: \(error)")
            }
            let before = try FileTree.snapshot(root: root)
            let plan = LibraryStore.copyPlan(root: root, prefix: "", snapshot: before)
            let decided: DecidedKey
            if importOptions.asLocalItem {
                let localKey = try database.query("SELECT key FROM items WHERE origin = 'local' AND source_path = ?", [.text(root)]).first?.string("key")
                decided = DecidedKey(key: localKey ?? ItemKey.local(), origin: .local,
                                     workshopID: sourceItem.project.workshopID.flatMap { WorkshopID.normalize($0) })
            } else {
                decided = try decideKey(source: root, project: sourceItem.project, explicit: importOptions.workshopID, nameRule: importOptions.folderNameRule)
            }
            guard ItemKey.isValid(decided.key) else { throw LibraryError.invalid("\(decided.key) cannot be an item key") }
            let final = paths.itemFolder(key: decided.key).path
            let digest = before.digest

            if !importOptions.force, let existing = try item(key: decided.key), existing.filesPresent,
               existing.sourceDigest == digest, existing.sourcePath == root,
               FileTree.entryKind(atPath: final + "/project.json") == .file {
                return ImportResult(key: existing.key, action: .unchanged, kind: existing.kind, title: existing.title, fileCount: existing.fileCount,
                                    sizeBytes: existing.sizeBytes, clonedFiles: 0, copiedFiles: 0, skipped: [], verification: importOptions.verification, stockItems: nil,
                                    notes: decided.note.map { [$0] } ?? [])
            }

            return try withImportLock(timeout: importOptions.lockTimeout) {
                removeStaleStaging()
                try requireSpace(for: expectedBytes(plan: plan, sourceRoot: root, allowClone: importOptions.allowClone))
                let staging = stagingPath(in: paths.items)
                var installed = false
                defer { if !installed { try? FileTree.removeTree(staging) } }

                let counts = try copy(plan: plan, to: staging, allowClone: importOptions.allowClone)
                importOptions.afterCopy?()
                var records: [FileRecord] = []
                var verificationError: Error?
                do {
                    records = try verifyCopy(plan: plan, staging: staging, mode: importOptions.verification)
                } catch {
                    verificationError = error
                }
                // The source must still be what it was when the copy started; otherwise the copy
                // may be a mixture of two states.
                let after = try? FileTree.snapshot(root: root)
                guard after?.digest == digest else {
                    throw LibraryError.sourceChanged("\(root) was modified while it was copied; nothing was imported")
                }
                if let verificationError { throw verificationError }

                let replaced = try install(staging: staging, at: final)
                installed = true
                let (loaded, summary) = summarize(folder: URL(fileURLWithPath: final, isDirectory: true))
                let fingerprint = LibraryStore.fingerprint(of: records)
                try database.transaction {
                    try writeItemRow(key: decided.key, origin: decided.origin, workshopID: decided.workshopID,
                                     relativePath: "items/" + decided.key, loaded: loaded, summary: summary,
                                     sizeBytes: plan.totalBytes, fileCount: plan.files.count, fingerprint: fingerprint,
                                     sourcePath: root, sourceDigest: digest, records: records, markImported: true)
                    // An item that is imported again is no longer one the owner asked to forget.
                    if decided.origin == .workshop, let id = decided.workshopID {
                        try database.run("DELETE FROM forgotten WHERE workshop_id = ?", [.text(id)])
                    }
                }
                let row = try requireItem(key: decided.key)
                return ImportResult(key: decided.key, action: replaced ? .replaced : .imported, kind: row.kind, title: row.title,
                                    fileCount: plan.files.count, sizeBytes: plan.totalBytes, clonedFiles: counts.cloned, copiedFiles: counts.copied,
                                    skipped: plan.skipped, verification: importOptions.verification, stockItems: nil,
                                    notes: decided.note.map { [$0] } ?? [])
            }
        }
    }

    // MARK: Import a bare video file

    /// True when the path names a regular file with one of the video extensions WEKit knows.
    public static func isVideoFile(_ url: URL) -> Bool {
        let path = PathTools.canonical(url)
        return FileTree.entryKind(atPath: path) == .file && Project.videoExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// What identifies the state of one source file: its name, size and modification time.
    static func fileDigest(path: String) -> (digest: String, size: Int64)? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let nanos = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        return ("file:" + FileTree.hex(SHA256Digest.of("\((path as NSString).lastPathComponent)\u{0}\(info.st_size)\u{0}\(nanos)")), Int64(info.st_size))
    }

    /// The `project.json` the library writes next to a video file that came without one.
    static func generatedVideoProject(fileName: String, title: String) throws -> Data {
        let object: [String: Any] = ["type": "video", "file": fileName, "title": title]
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw LibraryError.invalid("cannot write a project.json for \(fileName): \(error.localizedDescription)")
        }
    }

    /// Imports a bare video file as a local item of its own: the file is copied (cloned where the
    /// volume allows it) into `items/local-<uuid>/` and a `project.json` that names it is written
    /// next to the copy. The source file is only read. The same file imported again keeps its key;
    /// when it has not changed since, nothing is copied.
    @discardableResult
    public func importVideoFile(from source: URL, options importOptions: ImportOptions = ImportOptions()) throws -> ImportResult {
        try locked {
            let root = PathTools.canonical(source)
            try guardSource(root)
            guard let entry = FileTree.entryKind(atPath: root) else { throw LibraryError.notFound("\(root) does not exist") }
            guard entry == .file else { throw LibraryError.invalid("\(root) is not a file") }
            let fileName = (root as NSString).lastPathComponent
            guard Project.videoExtensions.contains((fileName as NSString).pathExtension.lowercased()) else {
                throw LibraryError.invalid("\(root) is not a video file (its extension is not one of \(Project.videoExtensions.sorted().joined(separator: ", ")))")
            }
            guard ItemKey.isValid(fileName) else {
                throw LibraryError.invalid("\(fileName) cannot be the name of a file inside an item")
            }
            guard let before = LibraryStore.fileDigest(path: root) else { throw LibraryError.invalid("\(root) is not a regular file") }
            let key = try database.query("SELECT key FROM items WHERE origin = 'local' AND source_path = ?", [.text(root)]).first?.string("key") ?? ItemKey.local()
            guard ItemKey.isValid(key) else { throw LibraryError.invalid("\(key) cannot be an item key") }
            let final = paths.itemFolder(key: key).path

            if !importOptions.force, let existing = try item(key: key), existing.filesPresent,
               existing.sourceDigest == before.digest, existing.sourcePath == root,
               FileTree.entryKind(atPath: final + "/project.json") == .file {
                return ImportResult(key: existing.key, action: .unchanged, kind: existing.kind, title: existing.title, fileCount: existing.fileCount,
                                    sizeBytes: existing.sizeBytes, clonedFiles: 0, copiedFiles: 0, skipped: [], verification: importOptions.verification, stockItems: nil)
            }

            var plan = CopyPlan()
            plan.files.append((fileName, root, before.size))
            let title = (fileName as NSString).deletingPathExtension
            let project = try LibraryStore.generatedVideoProject(fileName: fileName, title: title)

            return try withImportLock(timeout: importOptions.lockTimeout) {
                removeStaleStaging()
                try requireSpace(for: expectedBytes(plan: plan, sourceRoot: root, allowClone: importOptions.allowClone) + Int64(project.count))
                let staging = stagingPath(in: paths.items)
                var installed = false
                defer { if !installed { try? FileTree.removeTree(staging) } }

                let counts = try copy(plan: plan, to: staging, allowClone: importOptions.allowClone)
                importOptions.afterCopy?()
                var records: [FileRecord] = []
                var verificationError: Error?
                do {
                    records = try verifyCopy(plan: plan, staging: staging, mode: importOptions.verification)
                } catch {
                    verificationError = error
                }
                guard LibraryStore.fileDigest(path: root)?.digest == before.digest else {
                    throw LibraryError.sourceChanged("\(root) was modified while it was copied; nothing was imported")
                }
                if let verificationError { throw verificationError }

                // Ours, not a copy of anything: written after the comparison with the source.
                let projectPath = staging + "/project.json"
                do {
                    try project.write(to: URL(fileURLWithPath: projectPath))
                } catch {
                    throw LibraryError.io("cannot write \(projectPath): \(error.localizedDescription)")
                }
                var projectHash: String?
                if importOptions.verification == .full { projectHash = try FileTree.sha256(ofFile: projectPath) }
                records.append(FileRecord(path: "project.json", size: Int64(project.count), sha256: projectHash))
                records.sort { $0.path < $1.path }

                let replaced = try install(staging: staging, at: final)
                installed = true
                let (loaded, summary) = summarize(folder: URL(fileURLWithPath: final, isDirectory: true))
                let size = before.size + Int64(project.count)
                try database.transaction {
                    try writeItemRow(key: key, origin: .local, workshopID: nil, relativePath: "items/" + key, loaded: loaded, summary: summary,
                                     sizeBytes: size, fileCount: 2, fingerprint: LibraryStore.fingerprint(of: records),
                                     sourcePath: root, sourceDigest: before.digest, records: records, markImported: true)
                }
                let row = try requireItem(key: key)
                return ImportResult(key: key, action: replaced ? .replaced : .imported, kind: row.kind, title: row.title,
                                    fileCount: 2, sizeBytes: size, clonedFiles: counts.cloned, copiedFiles: counts.copied,
                                    skipped: [], verification: importOptions.verification, stockItems: nil,
                                    notes: ["a project.json was written next to the copy of \(fileName)"])
            }
        }
    }

    // MARK: Import the base installation

    /// True when the folder looks like the base installation of Wallpaper Engine (depot 431961).
    public static func isBaseInstallation(_ folder: URL) -> Bool {
        FileTree.entryKind(atPath: folder.appendingPathComponent("assets/shaders").path) == .directory
    }

    /// Imports the base installation: `assets` and `projects` are copied into `base/`. The other
    /// folders of the depot (the Windows program and its resources) are not copied.
    @discardableResult
    public func importBase(from source: URL, options importOptions: ImportOptions = ImportOptions()) throws -> ImportResult {
        try importBase(from: source, options: importOptions, projectGroups: nil)
    }

    /// The folders of `projects` that a base installation copied from a Windows PC brings along
    /// (increment 9): the stock wallpapers and the editor's templates. Its other folders (the
    /// owner's own projects, a backup of Workshop items) are imported as items of their own.
    static let baseProjectGroups = ["defaultprojects", "templates"]

    /// `importBase` that copies only the named folders of `projects` (nil: all of `projects`).
    func importBase(from source: URL, options importOptions: ImportOptions, projectGroups: [String]?) throws -> ImportResult {
        try locked {
            let root = PathTools.canonical(source)
            try guardSource(root)
            guard FileTree.entryKind(atPath: root) != nil else { throw LibraryError.notFound("\(root) does not exist") }
            guard LibraryStore.isBaseInstallation(URL(fileURLWithPath: root)) else {
                throw LibraryError.invalid("\(root) is not a base installation: it has no assets/shaders folder")
            }
            var parts = ["assets"]
            if FileTree.entryKind(atPath: root + "/projects") == .directory {
                if let projectGroups {
                    let names = ((try? FileManager.default.contentsOfDirectory(atPath: root + "/projects")) ?? []).sorted()
                    for name in names where projectGroups.contains(name.lowercased()) && FileTree.entryKind(atPath: root + "/projects/" + name) == .directory {
                        parts.append("projects/" + name)
                    }
                } else {
                    parts.append("projects")
                }
            }
            // The folders above a part ("projects" for "projects/defaultprojects"), each once.
            var parents: [String] = []
            for part in parts {
                let components = part.split(separator: "/").map(String.init)
                for depth in stride(from: 1, to: components.count, by: 1) {
                    let parent = components[0..<depth].joined(separator: "/")
                    if !parents.contains(parent) { parents.append(parent) }
                }
            }
            func snapshotParts() throws -> TreeSnapshot {
                var combined = TreeSnapshot()
                for parent in parents {
                    combined.entries.append(TreeEntry(path: parent, kind: .directory, size: 0, modifiedNanos: 0, linkTarget: nil))
                }
                for part in parts {
                    let snapshot = try FileTree.snapshot(root: root + "/" + part)
                    combined.entries.append(TreeEntry(path: part, kind: .directory, size: 0, modifiedNanos: 0, linkTarget: nil))
                    combined.entries += snapshot.prefixed(part)
                    combined.newestChange = max(combined.newestChange, snapshot.newestChange)
                }
                return combined
            }
            let before = try snapshotParts()
            var plan = CopyPlan()
            plan.directories += parents
            for part in parts {
                plan.directories.append(part)
                let partSnapshot = TreeSnapshot(entries: before.entries.compactMap { entry in
                    guard entry.path.hasPrefix(part + "/") else { return nil }
                    return TreeEntry(path: String(entry.path.dropFirst(part.count + 1)), kind: entry.kind, size: entry.size,
                                     modifiedNanos: entry.modifiedNanos, linkTarget: entry.linkTarget)
                }, newestChange: 0)
                let partPlan = LibraryStore.copyPlan(root: root + "/" + part, prefix: part, snapshot: partSnapshot)
                plan.directories += partPlan.directories
                plan.files += partPlan.files
                plan.links += partPlan.links
                plan.skipped += partPlan.skipped
            }
            let copiedTop = Set(parts.map { String($0.split(separator: "/").first ?? "") })
            var others = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
                .filter { !copiedTop.contains($0) && !FileTree.ignoredNames.contains($0) }.sorted()
            if projectGroups != nil, copiedTop.contains("projects") {
                others += ((try? FileManager.default.contentsOfDirectory(atPath: root + "/projects")) ?? [])
                    .filter { !parts.contains("projects/" + $0) && !FileTree.ignoredNames.contains($0) }.sorted().map { "projects/" + $0 }
            }
            if !others.isEmpty {
                plan.skipped.append("not needed and not copied: " + others.prefix(12).joined(separator: ", ") + (others.count > 12 ? " and \(others.count - 12) more" : ""))
            }
            let digest = before.digest
            let final = paths.base.path
            // The digest of the whole folder, as the Steam bridge computes it for the download, so
            // that `steam scan` can tell an imported base from a changed one (the folder also holds
            // the parts that are not copied).
            let treeDigest = (try? FileTree.snapshot(root: root))?.digest

            if !importOptions.force, try meta("base.source_digest") == digest, try meta("base.source_path") == root,
               FileTree.entryKind(atPath: paths.baseAssets.path + "/shaders") == .directory {
                if let treeDigest { try setMeta("base.tree_digest", treeDigest) }
                return ImportResult(key: LibraryStore.baseKey, action: .unchanged, kind: "base", title: "Base installation",
                                    fileCount: Int(try meta("base.file_count") ?? "") ?? 0, sizeBytes: Int64(try meta("base.size_bytes") ?? "") ?? 0,
                                    clonedFiles: 0, copiedFiles: 0, skipped: [], verification: importOptions.verification, stockItems: nil)
            }

            return try withImportLock(timeout: importOptions.lockTimeout) {
                removeStaleStaging()
                try requireSpace(for: expectedBytes(plan: plan, sourceRoot: root, allowClone: importOptions.allowClone))
                let staging = stagingPath(in: paths.root)
                var installed = false
                defer { if !installed { try? FileTree.removeTree(staging) } }

                let counts = try copy(plan: plan, to: staging, allowClone: importOptions.allowClone)
                importOptions.afterCopy?()
                var records: [FileRecord] = []
                var verificationError: Error?
                do {
                    records = try verifyCopy(plan: plan, staging: staging, mode: importOptions.verification)
                } catch {
                    verificationError = error
                }
                let after = try? snapshotParts()
                guard after?.digest == digest else {
                    throw LibraryError.sourceChanged("\(root) was modified while it was copied; nothing was imported")
                }
                if let verificationError { throw verificationError }

                let replaced = try install(staging: staging, at: final)
                installed = true
                let moment = nowSeconds
                var stock = 0
                try database.transaction {
                    try writeFileRecords(owner: LibraryStore.baseOwner, records: records)
                    try setMeta("base.source_path", root)
                    try setMeta("base.source_digest", digest)
                    try setMeta("base.imported_at", String(moment))
                    try setMeta("base.size_bytes", String(plan.totalBytes))
                    try setMeta("base.file_count", String(plan.files.count))
                    try setMeta("base.fingerprint", LibraryStore.fingerprint(of: records))
                    try setMeta("base.tree_digest", treeDigest)
                    // A new copy is provisional only when the Steam bridge says so afterwards.
                    try setMeta("base.provisional", nil)
                    var problems: [String] = []
                    stock = try registerStockItems(problems: &problems)
                    plan.skipped += problems
                }
                return ImportResult(key: LibraryStore.baseKey, action: replaced ? .replaced : .imported, kind: "base", title: "Base installation",
                                    fileCount: plan.files.count, sizeBytes: plan.totalBytes, clonedFiles: counts.cloned, copiedFiles: counts.copied,
                                    skipped: plan.skipped, verification: importOptions.verification, stockItems: stock)
            }
        }
    }

    /// True for a folder of the base installation that is a template of Wallpaper Engine's editor
    /// (`projects/templates/flag`, `…/gif` in the real depot of 2026-11-28) and no wallpaper: it
    /// has no title and no preview, and its `project.json` only tells the editor what to ask for.
    static func isEditorTemplate(folder: String, group: String) -> Bool {
        group.lowercased() == "templates" || FileTree.entryKind(atPath: folder + "/template.json") == .file
    }

    /// Gives every stock wallpaper under `base/projects/<group>/<name>/` an item row and marks
    /// stock rows whose folder is gone as missing. Editor templates get no row, and a row that an
    /// earlier version gave one is dropped. Returns how many stock wallpapers are present.
    func registerStockItems(problems: inout [String]) throws -> Int {
        var presentKeys: Set<String> = []
        var templateKeys: Set<String> = []
        let projects = paths.baseProjects.path
        if FileTree.entryKind(atPath: projects) == .directory {
            let groups = ((try? FileManager.default.contentsOfDirectory(atPath: projects)) ?? []).sorted()
            for group in groups where FileTree.entryKind(atPath: projects + "/" + group) == .directory {
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: projects + "/" + group)) ?? []).sorted()
                for name in names {
                    let folder = projects + "/" + group + "/" + name
                    guard FileTree.entryKind(atPath: folder) == .directory,
                          FileTree.entryKind(atPath: folder + "/project.json") == .file else { continue }
                    let candidate = group == "defaultprojects" ? name : group + "-" + name
                    if LibraryStore.isEditorTemplate(folder: folder, group: group) {
                        if let key = ItemKey.stock(folderName: candidate) { templateKeys.insert(key) }
                        continue
                    }
                    guard let key = ItemKey.stock(folderName: candidate), !presentKeys.contains(key) else {
                        problems.append("stock wallpaper \(group)/\(name): the name cannot be used as a key; not registered")
                        continue
                    }
                    let (loaded, summary) = summarize(folder: URL(fileURLWithPath: folder, isDirectory: true))
                    let snapshot = try FileTree.snapshot(root: folder)
                    try writeItemRow(key: key, origin: .stock, workshopID: nil, relativePath: "base/projects/\(group)/\(name)",
                                     loaded: loaded, summary: summary, sizeBytes: snapshot.totalBytes, fileCount: snapshot.fileCount,
                                     fingerprint: nil, sourcePath: nil, sourceDigest: nil, records: nil, markImported: true)
                    presentKeys.insert(key)
                }
            }
        }
        // A template that an earlier version listed as a wallpaper: the row goes, with everything
        // that hangs on it. Its files stay where they are, as part of the base copy.
        for key in templateKeys.subtracting(presentKeys).sorted() {
            guard try database.scalarInt("SELECT 1 FROM items WHERE key = ? AND origin = 'stock' LIMIT 1", [.text(key)]) != nil else { continue }
            for statement in ["DELETE FROM files WHERE owner = ?", "DELETE FROM favourites WHERE item_key = ?", "DELETE FROM collection_items WHERE item_key = ?",
                              "DELETE FROM item_settings WHERE item_key = ?", "DELETE FROM history WHERE item_key = ?",
                              "DELETE FROM playlist_items WHERE item_key = ?", "DELETE FROM presets WHERE item_key = ?", "DELETE FROM item_tags WHERE item_key = ?"] {
                try database.run(statement, [.text(key)])
            }
            try removeFromSearchIndex(key: key)
            try database.run("DELETE FROM items WHERE key = ?", [.text(key)])
            try itemRowDeleted(key: key)
        }
        for row in try database.query("SELECT key FROM items WHERE origin = 'stock' AND files_present = 1") {
            if let key = row.string("key"), !presentKeys.contains(key) {
                try database.run("UPDATE items SET files_present = 0, size_bytes = 0, file_count = 0, updated_at = ? WHERE key = ?", [.integer(nowSeconds), .text(key)])
            }
        }
        return presentKeys.count
    }

    // MARK: Remove

    /// Removes our copy of an item. The row stays (marked as missing) with its favourite mark,
    /// collections and settings, unless `forget` is set. Nothing outside the library is touched.
    public func remove(key: String, forget: Bool = false) throws {
        try locked {
            let item = try requireItem(key: key)
            guard item.origin != .stock else {
                throw LibraryError.invalid("\(key) is a stock wallpaper of the base installation; it is removed together with the base")
            }
            try withImportLock(timeout: 120) {
                // The folder is first renamed out of the way in one step; only then is the row
                // changed and the folder deleted. A folder that cannot be deleted stays under a
                // `.trash-` name (removed by a later import or rescan) instead of as half an item.
                var trash: String?
                var trashedFrom: String?
                if let relative = item.relativePath, relative.hasPrefix("items/") {
                    let folder = paths.root.appendingPathComponent(relative, isDirectory: true)
                    let itemsRoot = PathTools.canonical(paths.items)
                    let canonical = PathTools.canonical(folder)
                    guard canonical != itemsRoot, canonical.hasPrefix(itemsRoot + "/") else {
                        throw LibraryError.invalid("\(folder.path) is not inside the library's items folder; nothing was removed")
                    }
                    if FileTree.entryKind(atPath: canonical) != nil {
                        let target = paths.items.appendingPathComponent("\(LibraryStore.trashPrefix)\(getpid())-\(UUID().uuidString.prefix(8).lowercased())").path
                        guard rename(canonical, target) == 0 else { throw PathTools.posixError("cannot move aside", canonical) }
                        trash = target
                        trashedFrom = canonical
                    }
                }
                do {
                    try database.transaction {
                        try database.run("DELETE FROM files WHERE owner = ?", [.text(key)])
                        if forget {
                            for statement in ["DELETE FROM favourites WHERE item_key = ?", "DELETE FROM collection_items WHERE item_key = ?",
                                              "DELETE FROM item_settings WHERE item_key = ?", "DELETE FROM history WHERE item_key = ?",
                                              "DELETE FROM playlist_items WHERE item_key = ?", "DELETE FROM presets WHERE item_key = ?",
                                              "DELETE FROM item_tags WHERE item_key = ?", "DELETE FROM items WHERE key = ?"] {
                                try database.run(statement, [.text(key)])
                            }
                            try removeFromSearchIndex(key: key)
                            // Its hot keys and application rules go with it.
                            try itemRowDeleted(key: key)
                            // Forgotten means forgotten: no subscription row and no job keep it.
                            // (If the Steam client still lists the id, the next look at the client
                            // names it a subscription again, without a job: see `forgotten` below.)
                            if let id = item.workshopID {
                                try database.run("DELETE FROM subscriptions WHERE workshop_id = ?", [.text(id)])
                                try database.run("DELETE FROM downloads WHERE workshop_id = ?", [.text(id)])
                            }
                            // Steam's copy of a forgotten Workshop item is not pulled in again by
                            // itself: what was dropped is remembered by id and digest.
                            if item.origin == .workshop, let id = item.workshopID {
                                try database.run("""
                                    INSERT INTO forgotten(workshop_id, source_digest, forgotten_at) VALUES(?, ?, ?)
                                    ON CONFLICT(workshop_id) DO UPDATE SET source_digest = excluded.source_digest, forgotten_at = excluded.forgotten_at
                                    """, [.text(id), .optional(item.sourceDigest), .integer(nowSeconds)])
                            }
                            // An id that is still on a wanted list stays known, without files.
                            if let id = item.workshopID, try database.scalarInt("SELECT 1 FROM wanted_items WHERE workshop_id = ? LIMIT 1", [.text(id)]) != nil {
                                try ensurePlaceholder(workshopID: id, title: item.title, moment: nowSeconds)
                            }
                        } else {
                            try database.run("UPDATE items SET files_present = 0, size_bytes = 0, file_count = 0, fingerprint = NULL, updated_at = ? WHERE key = ?",
                                             [.integer(nowSeconds), .text(key)])
                        }
                    }
                } catch {
                    // The row could not be changed: put the folder back where the row says it is.
                    if let trash, let trashedFrom { _ = rename(trash, trashedFrom) }
                    throw error
                }
                if let trash { try? FileTree.removeTree(trash) }
            }
        }
    }

    /// Removes our copy of the base installation and marks the stock wallpapers as missing.
    public func removeBase() throws {
        try locked {
            try withImportLock(timeout: 120) {
                try FileTree.removeTree(paths.base.path)
                try database.transaction {
                    try database.run("DELETE FROM files WHERE owner = ?", [.text(LibraryStore.baseOwner)])
                    for key in ["base.source_path", "base.source_digest", "base.imported_at", "base.size_bytes", "base.file_count", "base.fingerprint", "base.provisional", "base.tree_digest",
                                "base.row_digest", "base.buildid"] {
                        try setMeta(key, nil)
                    }
                    var problems: [String] = []
                    _ = try registerStockItems(problems: &problems)
                }
            }
        }
    }

    // MARK: Rescan

    /// Looks at the folders again: refreshes every item from its `project.json`, marks items whose
    /// folder is gone, registers item folders that have no row, and rebuilds the search index.
    @discardableResult
    public func rescan(keys: [String]? = nil) throws -> RescanSummary {
        try locked {
            var summary = RescanSummary()
            try withImportLock(timeout: 120) {
                removeStaleStaging()
                let rows: [SQLRow]
                if let keys {
                    for key in keys { _ = try requireItem(key: key) }
                    rows = try keys.flatMap { try database.query("SELECT key, origin, workshop_id, relative_path FROM items WHERE key = ? AND origin != 'stock'", [.text($0)]) }
                } else {
                    rows = try database.query("SELECT key, origin, workshop_id, relative_path FROM items WHERE relative_path IS NOT NULL AND origin != 'stock'")
                }
                try database.transaction {
                    for row in rows {
                        guard let key = row.string("key"), let relative = row.string("relative_path") else { continue }
                        summary.checked += 1
                        let folder = paths.root.appendingPathComponent(relative, isDirectory: true)
                        guard FileTree.entryKind(atPath: folder.path + "/project.json") == .file else {
                            if try database.run("UPDATE items SET files_present = 0, size_bytes = 0, file_count = 0, updated_at = ? WHERE key = ? AND files_present = 1",
                                                [.integer(nowSeconds), .text(key)]) > 0 {
                                summary.nowMissing.append(key)
                            }
                            continue
                        }
                        let (loaded, scan) = summarize(folder: folder)
                        let snapshot = try FileTree.snapshot(root: folder.path)
                        try writeItemRow(key: key, origin: ItemOrigin(rawValue: row.string("origin") ?? "") ?? .local, workshopID: row.string("workshop_id"),
                                         relativePath: relative, loaded: loaded, summary: scan, sizeBytes: snapshot.totalBytes, fileCount: snapshot.fileCount,
                                         fingerprint: nil, sourcePath: nil, sourceDigest: nil, records: nil, markImported: false)
                        summary.updated += 1
                    }
                    if keys == nil {
                        try adoptRowlessFolders(adopted: &summary.adopted, problems: &summary.problems)
                        summary.stockItems = try registerStockItems(problems: &summary.problems)
                    }
                }
                if keys == nil { try rebuildSearchIndex() }
            }
            return summary
        }
    }

    /// Registers every item folder in `items/` that has no row: a folder dropped in by hand, or one
    /// that an import had moved into place when its process died before the row was written.
    /// A folder named like a Workshop id becomes that Workshop item, anything else a local item.
    /// Runs inside the caller's transaction and import lock.
    func adoptRowlessFolders(adopted: inout [String], problems: inout [String]) throws {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: paths.items.path)) ?? []).sorted()
        for name in names where !name.hasPrefix(".") {
            let folder = paths.items.appendingPathComponent(name, isDirectory: true)
            guard FileTree.entryKind(atPath: folder.path) == .directory else { continue }
            if try database.scalarInt("SELECT 1 FROM items WHERE relative_path = ?", [.text("items/" + name)]) != nil { continue }
            guard ItemKey.isValid(name), FileTree.entryKind(atPath: folder.path + "/project.json") == .file else {
                problems.append("items/\(name): not an item folder; left alone")
                continue
            }
            let workshopID = WorkshopID.normalize(name).flatMap { $0 == name ? $0 : nil }
            let snapshot = try FileTree.snapshot(root: folder.path)
            var records: [FileRecord] = []
            for entry in snapshot.entries where entry.kind == .file {
                records.append(FileRecord(path: entry.path, size: entry.size, sha256: try FileTree.sha256(ofFile: folder.path + "/" + entry.path)))
            }
            let (loaded, scan) = summarize(folder: folder)
            try writeItemRow(key: name, origin: workshopID != nil ? .workshop : .local, workshopID: workshopID,
                             relativePath: "items/" + name, loaded: loaded, summary: scan, sizeBytes: snapshot.totalBytes,
                             fileCount: snapshot.fileCount, fingerprint: LibraryStore.fingerprint(of: records),
                             sourcePath: nil, sourceDigest: nil, records: records, markImported: true)
            adopted.append(name)
        }
    }

    /// What `recoverLeftovers` found.
    public struct RecoverySummary: Codable, Sendable, Equatable {
        /// Staging and trash folders of a process that no longer exists; they were removed.
        public var removed: [String] = []
        /// Item folders without a row (an import that died between moving the copy into place and
        /// recording it); they were registered and are shown again.
        public var adopted: [String] = []
        public var problems: [String] = []

        public init() {}

        public var isEmpty: Bool { removed.isEmpty && adopted.isEmpty }
    }

    /// Clears up after an import or removal that was cut short (the process was killed, the Mac
    /// lost power): removes what a dead process left half-copied and registers complete item
    /// folders that have no row yet. Cheap when there is nothing to do; unlike `rescan` it does not
    /// read the items that are already registered. Throws `busy` when another process is importing
    /// right now and `lockTimeout` passes; nothing is touched then.
    @discardableResult
    public func recoverLeftovers(lockTimeout: Double = 0) throws -> RecoverySummary {
        try locked {
            var summary = RecoverySummary()
            try withImportLock(timeout: lockTimeout) {
                summary.removed = removeStaleStaging()
                try database.transaction {
                    try adoptRowlessFolders(adopted: &summary.adopted, problems: &summary.problems)
                }
            }
            return summary
        }
    }

    // MARK: Verify

    func verifyFiles(key: String, owner: String, root: String, prefix: String, quick: Bool) throws -> VerifyReport {
        var report = VerifyReport(key: key, ok: true, checkedFiles: 0, mode: "full", problems: [])
        var problemCount = 0
        func problem(_ text: String) {
            problemCount += 1
            if report.problems.count < 50 { report.problems.append(text) }
        }
        guard FileTree.entryKind(atPath: root) == .directory else {
            report.ok = false
            report.problems = ["the folder \(root) does not exist"]
            return report
        }
        let rows: [SQLRow]
        if prefix.isEmpty {
            rows = try database.query("SELECT path, size, sha256 FROM files WHERE owner = ? ORDER BY path", [.text(owner)])
        } else {
            rows = try database.query("SELECT path, size, sha256 FROM files WHERE owner = ? AND substr(path, 1, ?) = ? ORDER BY path",
                                      [.text(owner), .int(prefix.unicodeScalars.count), .text(prefix)])
        }
        guard !rows.isEmpty else {
            report.ok = false
            report.mode = "none"
            report.problems = ["no file records for \(key); import it again to record them"]
            return report
        }
        let snapshot = try FileTree.snapshot(root: root)
        var onDisk: [String: TreeEntry] = [:]
        for entry in snapshot.entries where entry.kind == .file { onDisk[prefix + entry.path] = entry }
        var sizesOnly = quick
        for row in rows {
            guard let path = row.string("path") else { continue }
            report.checkedFiles += 1
            guard let entry = onDisk.removeValue(forKey: path) else {
                problem("\(path): missing")
                continue
            }
            if entry.size != row.int("size") ?? -1 {
                problem("\(path): \(entry.size) bytes, \(row.int("size") ?? 0) were recorded")
                continue
            }
            guard !quick else { continue }
            guard let recorded = row.string("sha256") else {
                sizesOnly = true
                continue
            }
            let actual = try FileTree.sha256(ofFile: root + "/" + String(path.dropFirst(prefix.count)))
            if actual != recorded { problem("\(path): the contents changed") }
        }
        for path in onDisk.keys.sorted() { problem("\(path): not recorded at import") }
        if sizesOnly { report.mode = "sizes" }
        if problemCount > report.problems.count { report.problems.append("and \(problemCount - report.problems.count) more") }
        report.ok = problemCount == 0
        return report
    }

    /// Compares our copy of an item with what was recorded when it was imported.
    public func verify(key: String, quick: Bool = false) throws -> VerifyReport {
        try locked {
            let item = try requireItem(key: key)
            guard item.filesPresent, let relative = item.relativePath else {
                return VerifyReport(key: key, ok: false, checkedFiles: 0, mode: "none", problems: ["the library holds no files for this item"])
            }
            let root = paths.root.appendingPathComponent(relative, isDirectory: true).path
            if item.origin == .stock, relative.hasPrefix("base/") {
                return try verifyFiles(key: key, owner: LibraryStore.baseOwner, root: root, prefix: String(relative.dropFirst(5)) + "/", quick: quick)
            }
            return try verifyFiles(key: key, owner: key, root: root, prefix: "", quick: quick)
        }
    }

    public func verifyBase(quick: Bool = false) throws -> VerifyReport {
        try locked {
            try verifyFiles(key: LibraryStore.baseKey, owner: LibraryStore.baseOwner, root: paths.base.path, prefix: "", quick: quick)
        }
    }

    /// The keys of every item whose files the library holds.
    public func presentKeys() throws -> [String] {
        try locked { try database.query("SELECT key FROM items WHERE files_present = 1 ORDER BY key").compactMap { $0.string("key") } }
    }

    // MARK: Steam downloads

    public func libraryState(of download: SteamDownload) throws -> SteamDownload.LibraryState {
        try locked {
            if download.kind == .baseDepot, download.isRowInstall {
                // The installed row has its own memory: the state of that folder the library took
                // its base from, or found to hold the same files (`importRowBase`). So the row and
                // a depot download never replace each other's copy in turns.
                guard FileTree.entryKind(atPath: paths.baseAssets.path) == .directory else { return .new }
                guard let digest = try meta("base.row_digest") else { return .changed }
                return digest == download.sourceDigest ? .imported : .changed
            }
            if download.kind == .baseDepot {
                guard FileTree.entryKind(atPath: paths.baseAssets.path) == .directory, let digest = try meta("base.tree_digest") ?? meta("base.source_digest") else { return .new }
                return digest == download.sourceDigest ? .imported : .changed
            }
            guard let id = download.workshopID else { return .new }
            if let item = try item(key: id) {
                if item.filesPresent {
                    return item.sourceDigest == download.sourceDigest ? .imported : .changed
                }
                if item.sourceDigest != nil {
                    return item.sourceDigest == download.sourceDigest ? .removed : .new
                }
            }
            // Removed with --forget: the row is gone, the digest of Steam's copy is remembered.
            if let forgotten = try database.query("SELECT source_digest FROM forgotten WHERE workshop_id = ?", [.text(id)]).first?.string("source_digest"),
               forgotten == download.sourceDigest {
                return .removed
            }
            return .new
        }
    }

    /// Fills in, for every download of a scan, whether the library has it.
    public func annotate(_ scan: inout SteamScan) throws {
        for index in scan.downloads.indices {
            scan.downloads[index].libraryState = try libraryState(of: scan.downloads[index])
        }
    }

    /// Records whether the library's base installation was taken from a download that had not
    /// shown an end signal (nil clears the mark).
    public func setBaseProvisional(_ reason: String?) throws {
        try locked { try setMeta("base.provisional", reason) }
    }

    public func baseProvisional() throws -> String? {
        try locked { try meta("base.provisional") }
    }

    /// Imports one download that the bridge found. The folder is taken from the gate, so only an
    /// item or depot folder of app 431960 can be named.
    @discardableResult
    public func importDownload(_ download: SteamDownload, gate: SteamGate, options importOptions: ImportOptions = ImportOptions()) throws -> ImportResult {
        let folder = try gate.contentFolderURL(download.location)
        var importOptions = importOptions
        switch download.kind {
        case .baseDepot:
            if download.isRowInstall { return try importRowBase(download, folder: folder, options: importOptions) }
            return try importBase(from: folder, options: importOptions)
        case .workshopItem, .depotItem:
            importOptions.workshopID = download.workshopID
            let result = try importItem(from: folder, options: importOptions)
            // The manifest the client names for these files: what a later update is told by.
            if download.kind == .workshopItem, let manifest = download.installedManifest {
                try setInstalledManifest(key: result.key, manifest)
            }
            return result
        }
    }
}

enum SHA256Digest {
    static func of(_ text: String) -> [UInt8] {
        Array(SHA256.hash(data: Data(text.utf8)))
    }
}
