import Foundation

/// A node of Valve's text KeyValues format ("VDF"), as used by Steam's library folders file and by `*.acf`.
public enum VDFNode: Sendable, Equatable {
    case string(String)
    /// Keys in file order. A key can occur more than once.
    case object([VDFPair])

    public var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    public var pairs: [VDFPair] {
        if case .object(let pairs) = self { return pairs }
        return []
    }

    /// The first value under `key`, compared without regard to case (Steam writes both
    /// "LibraryFolders" and "libraryfolders").
    public subscript(_ key: String) -> VDFNode? {
        let wanted = key.lowercased()
        return pairs.first { $0.key.lowercased() == wanted }?.value
    }
}

public struct VDFPair: Sendable, Equatable {
    public let key: String
    public let value: VDFNode
}

/// A small reader for the text form. Quoted and bare tokens, `{ }` blocks, `//` comments, the
/// escapes `\\ \" \n \t \r`, and `[$CONDITION]` markers (skipped). The binary form is not read.
public enum VDF {
    public static let maximumBytes = 8 * 1024 * 1024
    public static let maximumDepth = 64
    public static let maximumPairs = 1_000_000

    private enum Token: Equatable {
        case text(String)
        case open
        case close
    }

    /// - Parameter quotingKeys: false keeps every word of the text out of an error: a damaged
    ///   file is then described by a byte position only. Used for the client's two manifests,
    ///   which hold the number of the Steam account; in a damaged file that number can stand
    ///   where a key is expected, and an error text reaches notes and command output.
    public static func parse(_ text: String, quotingKeys: Bool = true) throws -> VDFNode {
        let bytes = Array(text.utf8)
        guard bytes.count <= maximumBytes else {
            throw LibraryError.invalid("VDF text is larger than \(maximumBytes) bytes")
        }
        var position = 0
        var pairCount = 0
        let pairs = try parsePairs(bytes, &position, depth: 0, pairCount: &pairCount, topLevel: true, quotingKeys: quotingKeys)
        return .object(pairs)
    }

    private static func parsePairs(_ bytes: [UInt8], _ position: inout Int, depth: Int,
                                   pairCount: inout Int, topLevel: Bool, quotingKeys: Bool) throws -> [VDFPair] {
        guard depth <= maximumDepth else { throw LibraryError.invalid("VDF blocks nested deeper than \(maximumDepth)") }
        var pairs: [VDFPair] = []
        while true {
            guard let token = try nextToken(bytes, &position) else {
                if topLevel { return pairs }
                throw LibraryError.invalid("VDF text ends inside a block")
            }
            switch token {
            case .close:
                if topLevel { throw LibraryError.invalid("VDF text has a closing brace without a block") }
                return pairs
            case .open:
                throw LibraryError.invalid("VDF block without a key")
            case .text(let key):
                let keyEnd = position
                func named() -> String { quotingKeys ? "VDF key \"\(key.prefix(64))\"" : "the VDF key that ends at byte \(keyEnd)" }
                guard let valueToken = try nextToken(bytes, &position) else {
                    throw LibraryError.invalid("\(named()) has no value")
                }
                pairCount += 1
                guard pairCount <= maximumPairs else { throw LibraryError.invalid("VDF text has more than \(maximumPairs) keys") }
                switch valueToken {
                case .text(let value): pairs.append(VDFPair(key: key, value: .string(value)))
                case .open:
                    let children = try parsePairs(bytes, &position, depth: depth + 1, pairCount: &pairCount, topLevel: false, quotingKeys: quotingKeys)
                    pairs.append(VDFPair(key: key, value: .object(children)))
                case .close:
                    throw LibraryError.invalid("\(named()) is followed by a closing brace")
                }
            }
        }
    }

    private static func nextToken(_ bytes: [UInt8], _ position: inout Int) throws -> Token? {
        while position < bytes.count {
            let byte = bytes[position]
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0 {
                position += 1
            } else if byte == 0x2F, position + 1 < bytes.count, bytes[position + 1] == 0x2F {
                while position < bytes.count, bytes[position] != 0x0A { position += 1 }
            } else if byte == 0x5B {
                // A condition such as [$WIN32]: skipped to the closing bracket.
                while position < bytes.count, bytes[position] != 0x5D, bytes[position] != 0x0A { position += 1 }
                if position < bytes.count { position += 1 }
            } else if position == 0, byte == 0xEF, bytes.count >= 3, bytes[1] == 0xBB, bytes[2] == 0xBF {
                position = 3
            } else {
                break
            }
        }
        guard position < bytes.count else { return nil }
        let byte = bytes[position]
        if byte == 0x7B { position += 1; return .open }
        if byte == 0x7D { position += 1; return .close }
        if byte == 0x22 {
            position += 1
            var value: [UInt8] = []
            while true {
                guard position < bytes.count else { throw LibraryError.invalid("VDF text ends inside a quoted string") }
                let current = bytes[position]
                if current == 0x22 { position += 1; break }
                if current == 0x5C, position + 1 < bytes.count {
                    let escaped = bytes[position + 1]
                    switch escaped {
                    case 0x6E: value.append(0x0A)
                    case 0x74: value.append(0x09)
                    case 0x72: value.append(0x0D)
                    case 0x5C: value.append(0x5C)
                    case 0x22: value.append(0x22)
                    default:
                        value.append(current)
                        value.append(escaped)
                    }
                    position += 2
                    continue
                }
                value.append(current)
                position += 1
            }
            return .text(String(decoding: value, as: UTF8.self))
        }
        let start = position
        while position < bytes.count {
            let current = bytes[position]
            if current == 0x20 || current == 0x09 || current == 0x0A || current == 0x0D || current == 0x7B || current == 0x7D || current == 0x22 { break }
            position += 1
        }
        return .text(String(decoding: bytes[start..<position], as: UTF8.self))
    }
}

/// The library folders named by Steam's library folders file.
public enum SteamLibraryFolders {
    /// Both layouts are read: the current one (`"0" { "path" "…" }`) and the old one (`"1" "…"`).
    public static func paths(from root: VDFNode) -> [String] {
        let container = root["libraryfolders"] ?? root
        var paths: [String] = []
        for pair in container.pairs {
            guard !pair.key.isEmpty, pair.key.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { continue }
            switch pair.value {
            case .string(let path):
                if !path.isEmpty { paths.append(path) }
            case .object:
                if let path = pair.value["path"]?.stringValue, !path.isEmpty { paths.append(path) }
            }
        }
        return paths
    }
}

/// What the Workshop manifest of app 431960 (`appworkshop_431960.acf`) says. Only the fields the bridge needs are
/// taken; the file also names the subscribing account, which is never read out of the tree.
public struct WorkshopManifest: Sendable, Equatable, Codable {
    public struct Installed: Sendable, Equatable, Codable {
        public var size: Int64?
        public var timeUpdated: Int64?
        public var manifest: String?
    }

    public var appID: String?
    public var needsDownload: Bool
    public var needsUpdate: Bool
    public var sizeOnDisk: Int64?
    /// Workshop id to the installed record.
    public var installed: [String: Installed]
    /// The installed ids in the order of the file.
    public var installedOrder: [String] = []
    /// The ids of `WorkshopItemDetails` whose `subscribedby` is present and not "0", in the order
    /// of the file (increment 9: what marks a subscription; `Packages/LibraryKit/NOTES.md`,
    /// "Windows files"). Which account subscribed is looked at only to tell "someone" from "no
    /// one"; the number is never kept.
    public var subscribed: [String] = []
    /// How many entries `WorkshopItemDetails` has.
    public var detailsCount = 0

    /// One entry of `WorkshopItemDetails`: what the client knows about an item it keeps for the
    /// account (amendment of 2026-12-02). `subscribedby` is not among the fields: it is looked at
    /// only inside `init(root:)` and never leaves it.
    public struct Detail: Sendable, Equatable, Codable {
        /// The manifest of the files the client has.
        public var manifest: String?
        public var timeUpdated: Int64?
        /// The manifest the Workshop has now; differs from `manifest` while an update is due.
        public var latestManifest: String?
        public var latestTimeUpdated: Int64?

        /// True when the client knows a newer version than the one it holds.
        public var updateDue: Bool {
            guard let manifest, let latestManifest, !latestManifest.isEmpty, latestManifest != "0" else { return false }
            return manifest != latestManifest
        }
    }

    /// Workshop id to its entry of `WorkshopItemDetails`.
    public var details: [String: Detail] = [:]
    /// The ids of `WorkshopItemDetails` in the order of the file: the client's list.
    public var detailsOrder: [String] = []
    /// The file has its `AppWorkshop` block, and that block a `WorkshopItemDetails` block.
    public var hasAppBlock = false
    public var hasDetailsBlock = false

    /// True for a file that can speak about the account's subscriptions: the `AppWorkshop` block
    /// of app 431960 with a `WorkshopItemDetails` block (the client writes that block also when
    /// it is empty). An empty file, a file of zero bytes or of blank space, and a file with only
    /// its head are not whole: what they do not list says nothing.
    public var isWhole: Bool { hasAppBlock && hasDetailsBlock && appID?.trimmingCharacters(in: .whitespaces) == SteamGate.appID }

    public init(root: VDFNode) {
        let block = root["AppWorkshop"]
        let app = block ?? root
        if case .object? = block { hasAppBlock = true }
        if case .object? = app["WorkshopItemDetails"] { hasDetailsBlock = true }
        appID = app["appid"]?.stringValue
        needsDownload = (app["NeedsDownload"]?.stringValue ?? "0") != "0"
        needsUpdate = (app["NeedsUpdate"]?.stringValue ?? "0") != "0"
        sizeOnDisk = app["SizeOnDisk"]?.stringValue.flatMap { Int64($0) }
        var records: [String: Installed] = [:]
        var order: [String] = []
        for pair in app["WorkshopItemsInstalled"]?.pairs ?? [] {
            guard let id = WorkshopID.normalize(pair.key) else { continue }
            if records[id] == nil { order.append(id) }
            records[id] = Installed(
                size: pair.value["size"]?.stringValue.flatMap { Int64($0) },
                timeUpdated: pair.value["timeupdated"]?.stringValue.flatMap { Int64($0) },
                manifest: pair.value["manifest"]?.stringValue)
        }
        installed = records
        installedOrder = order
        var subscribedIDs: [String] = []
        var seen: Set<String> = []
        var details = 0
        var detailRecords: [String: Detail] = [:]
        var detailOrder: [String] = []
        func text(_ node: VDFNode, _ name: String) -> String? {
            guard let value = node[name]?.stringValue?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
            return value
        }
        for pair in app["WorkshopItemDetails"]?.pairs ?? [] {
            guard let id = WorkshopID.normalize(pair.key) else { continue }
            details += 1
            if detailRecords[id] == nil { detailOrder.append(id) }
            detailRecords[id] = Detail(manifest: text(pair.value, "manifest"), timeUpdated: text(pair.value, "timeupdated").flatMap { Int64($0) },
                                       latestManifest: text(pair.value, "latest_manifest"),
                                       latestTimeUpdated: text(pair.value, "latest_timeupdated").flatMap { Int64($0) })
            let subscriber = pair.value["subscribedby"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
            let isSomeone = !subscriber.isEmpty && WorkshopID.normalize(subscriber) != nil
            if isSomeone, seen.insert(id).inserted { subscribedIDs.append(id) }
        }
        subscribed = subscribedIDs
        detailsCount = details
        self.details = detailRecords
        detailsOrder = detailOrder
    }
}

/// What `appmanifest_431960.acf` says about the row of app 431960 in the client's library. Only
/// these fields are taken; the file also names the last owner, which is never read out.
public struct SteamAppManifest: Sendable, Equatable, Codable {
    public var appID: String?
    /// The client's state bits. 4 is "fully installed"; other bits mean an update is due or running.
    public var stateFlags: Int
    public var buildID: String?
    public var installDir: String?

    /// The bit that says the app is installed.
    public static let installedFlag = 4

    public init(root: VDFNode) {
        let app = root["AppState"] ?? root
        appID = app["appid"]?.stringValue
        stateFlags = app["StateFlags"]?.stringValue.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0
        buildID = app["buildid"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        installDir = app["installdir"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// StateFlags has bit 4 and an install folder is named.
    public var isInstalled: Bool { stateFlags & SteamAppManifest.installedFlag != 0 && installDir != nil }
    /// Installed and nothing else pending: the files are not being changed by the client.
    public var isSettled: Bool { stateFlags == SteamAppManifest.installedFlag && installDir != nil }
}
