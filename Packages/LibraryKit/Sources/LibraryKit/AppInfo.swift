import CryptoKit
import Foundation

// The reader and writer of the Steam client's application cache file (format 29) and the edit of
// one entry that gives app 431960 a launch entry for macOS.
//
// This file knows the format and nothing else: it opens no file and names no path. The only code
// that reads the real file and writes it back is `SteamRowGate`.
//
// PROVENANCE: written anew for this package. The layout was learned from the coordinator's own
// read-only prototype of 2026-12-02 (content/reports/steam-launch/purchased-row/, Python, written
// in this project) and checked against the shape of the client's file on this Mac; no third-party
// code was used. Fixtures in the tests are synthetic.
//
// Layout (all numbers little-endian):
//
//   0   u32  magic 0x07564429
//   4   u32  universe
//   8   i64  offset of the string table
//   16  entries, each:
//         u32 app id (0 ends the list)
//         u32 size: the number of bytes that follow this field
//         u32 info state, u32 last updated, u64 access token
//         20  SHA-1 of the text form (never recomputed here)
//         u32 change number
//         20  SHA-1 of the binary key-values that follow
//         ..  binary key-values; keys are u32 indexes into the string table
//   T   string table: u32 count, then that many zero-terminated strings
//
// Binary key-values: a node is one type byte, a u32 key index and a value; 0x08 ends a map.
// Types: 0x00 map, 0x01 zero-terminated string, 0x02 0x03 0x04 0x06 four bytes, 0x07 0x0A eight.

/// Why the application cache could not be read or edited.
public enum AppInfoError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file is not in the one format this code knows, or the entry is not shaped as expected.
    case formatChanged(String)
    /// The file has no entry for the application.
    case noEntry(UInt32)

    public var description: String {
        switch self {
        case .formatChanged(let what): return what
        case .noEntry(let appID): return "the application cache has no entry for app \(appID)"
        }
    }
}

/// One node of an entry's binary key-values.
public struct AppInfoNode: Sendable, Equatable {
    public enum Value: Sendable, Equatable {
        case map([AppInfoNode])
        /// The bytes of a string without its terminating zero.
        case string([UInt8])
        /// The four or eight raw bytes of a number.
        case fixed([UInt8])
    }

    public var type: UInt8
    /// Index into the string table.
    public var key: UInt32
    public var value: Value

    public init(type: UInt8, key: UInt32, value: Value) {
        self.type = type
        self.key = key
        self.value = value
    }

    public var children: [AppInfoNode]? {
        if case .map(let nodes) = value { return nodes }
        return nil
    }

    public var text: String? {
        if case .string(let bytes) = value { return String(decoding: bytes, as: UTF8.self) }
        return nil
    }
}

/// The application cache as bytes plus what was found in them. Nothing is decoded lazily: a value
/// of this type exists only for a file whose header, entry list and string table were all read.
public struct AppInfoFile: Sendable, Equatable {
    public static let magic: UInt32 = 0x0756_4429
    /// The format version that magic stands for.
    public static let version = 29
    static let fileHeaderLength = 16
    /// From the app id to the end of the binary SHA-1.
    static let entryHeaderLength = 68
    static let maximumDepth = 64
    static let maximumStrings = 1_000_000

    public struct Entry: Sendable, Equatable {
        public let appID: UInt32
        /// Where the entry starts (its app id field).
        public let offset: Int
        /// The size field: the number of bytes after it.
        public let size: Int
        public let infoState: UInt32
        public let lastUpdated: UInt32
        public let textSHA1: [UInt8]
        public let changeNumber: UInt32
        public let binarySHA1: [UInt8]

        /// The whole entry, header included.
        public var range: Range<Int> { offset..<(offset + 8 + size) }
        /// The binary key-values.
        public var keyValues: Range<Int> { (offset + AppInfoFile.entryHeaderLength)..<(offset + 8 + size) }
    }

    public let bytes: [UInt8]
    public let universe: UInt32
    public let stringTableOffset: Int
    /// The strings of the table as bytes, in file order.
    public let strings: [[UInt8]]
    public let entries: [Entry]
    /// Where the app id 0 that ends the entry list stands.
    public let terminatorOffset: Int

    private static func u32(_ bytes: [UInt8], _ position: Int) throws -> UInt32 {
        guard position >= 0, position + 4 <= bytes.count else {
            throw AppInfoError.formatChanged("the file ends inside a number at byte \(position) (truncated)")
        }
        return UInt32(bytes[position]) | UInt32(bytes[position + 1]) << 8 | UInt32(bytes[position + 2]) << 16 | UInt32(bytes[position + 3]) << 24
    }

    static func littleEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    static func littleEndian(_ value: Int64) -> [UInt8] {
        let pattern = UInt64(bitPattern: value)
        return (0..<8).map { UInt8((pattern >> (8 * UInt64($0))) & 0xFF) }
    }

    public init(data: Data) throws {
        try self.init(bytes: [UInt8](data))
    }

    public init(bytes: [UInt8]) throws {
        guard bytes.count >= AppInfoFile.fileHeaderLength else {
            throw AppInfoError.formatChanged("the file has \(bytes.count) bytes, fewer than its header (truncated)")
        }
        let magic = try AppInfoFile.u32(bytes, 0)
        guard magic == AppInfoFile.magic else {
            throw AppInfoError.formatChanged(String(format: "magic 0x%08x, expected 0x%08x (format %d)", magic, AppInfoFile.magic, AppInfoFile.version))
        }
        universe = try AppInfoFile.u32(bytes, 4)
        let low = UInt64(try AppInfoFile.u32(bytes, 8)), high = UInt64(try AppInfoFile.u32(bytes, 12))
        let rawOffset = Int64(bitPattern: low | high << 32)
        guard rawOffset >= Int64(AppInfoFile.fileHeaderLength + 4), rawOffset <= Int64(bytes.count) - 4 else {
            throw AppInfoError.formatChanged("the string table offset \(rawOffset) is outside the file of \(bytes.count) bytes (truncated)")
        }
        let tableOffset = Int(rawOffset)

        // The entries.
        var found: [Entry] = []
        var position = AppInfoFile.fileHeaderLength
        var terminator = -1
        while true {
            guard position + 4 <= tableOffset else {
                throw AppInfoError.formatChanged("the entry list runs into the string table at byte \(position)")
            }
            let appID = try AppInfoFile.u32(bytes, position)
            if appID == 0 {
                terminator = position
                break
            }
            let size = Int(try AppInfoFile.u32(bytes, position + 4))
            guard size >= AppInfoFile.entryHeaderLength - 8 + 1, position + 8 + size <= tableOffset else {
                throw AppInfoError.formatChanged("entry \(appID) at byte \(position) has size \(size), which does not fit before the string table")
            }
            found.append(Entry(appID: appID, offset: position, size: size,
                               infoState: try AppInfoFile.u32(bytes, position + 8),
                               lastUpdated: try AppInfoFile.u32(bytes, position + 12),
                               textSHA1: Array(bytes[(position + 24)..<(position + 44)]),
                               changeNumber: try AppInfoFile.u32(bytes, position + 44),
                               binarySHA1: Array(bytes[(position + 48)..<(position + 68)])))
            position += 8 + size
        }

        // The string table.
        let count = Int(try AppInfoFile.u32(bytes, tableOffset))
        guard count <= AppInfoFile.maximumStrings, count <= bytes.count - tableOffset - 4 else {
            throw AppInfoError.formatChanged("the string table announces \(count) strings, more than the file can hold (truncated)")
        }
        var table: [[UInt8]] = []
        table.reserveCapacity(count)
        var cursor = tableOffset + 4
        for index in 0..<count {
            guard cursor < bytes.count, let end = bytes[cursor...].firstIndex(of: 0) else {
                throw AppInfoError.formatChanged("the string table ends inside string \(index) of \(count) (truncated)")
            }
            table.append(Array(bytes[cursor..<end]))
            cursor = end + 1
        }

        self.bytes = bytes
        stringTableOffset = tableOffset
        strings = table
        entries = found
        terminatorOffset = terminator
    }

    public func entry(_ appID: UInt32) -> Entry? {
        entries.first { $0.appID == appID }
    }

    /// The index of a key in the string table, when the table has it.
    public func keyIndex(_ name: String) -> UInt32? {
        let wanted = Array(name.utf8)
        return strings.firstIndex(of: wanted).map { UInt32($0) }
    }

    public func keyName(_ index: UInt32) -> String? {
        Int(index) < strings.count ? String(decoding: strings[Int(index)], as: UTF8.self) : nil
    }

    /// The SHA-1 of an entry's binary key-values as the file has them now.
    public func computedBinarySHA1(of entry: Entry) -> [UInt8] {
        Array(Insecure.SHA1.hash(data: Data(bytes[entry.keyValues])))
    }

    /// The app ids whose stored binary SHA-1 is not the SHA-1 of their key-values.
    public func entriesWithWrongDigest() -> [UInt32] {
        entries.filter { computedBinarySHA1(of: $0) != $0.binarySHA1 }.map(\.appID)
    }

    // MARK: Key-values

    /// The key-values of one entry as a tree. The whole range must be used up exactly.
    public func tree(of entry: Entry) throws -> [AppInfoNode] {
        var position = entry.keyValues.lowerBound
        let nodes = try parseMap(&position, end: entry.keyValues.upperBound, depth: 0, appID: entry.appID)
        guard position == entry.keyValues.upperBound else {
            throw AppInfoError.formatChanged("entry \(entry.appID): its key-values end at byte \(position), the entry at \(entry.keyValues.upperBound)")
        }
        return nodes
    }

    private func parseMap(_ position: inout Int, end: Int, depth: Int, appID: UInt32) throws -> [AppInfoNode] {
        guard depth <= AppInfoFile.maximumDepth else {
            throw AppInfoError.formatChanged("entry \(appID): key-values nested deeper than \(AppInfoFile.maximumDepth)")
        }
        var nodes: [AppInfoNode] = []
        while true {
            guard position < end else {
                throw AppInfoError.formatChanged("entry \(appID): its key-values end without the end mark (truncated)")
            }
            let type = bytes[position]
            position += 1
            if type == 0x08 { return nodes }
            guard position + 4 <= end else {
                throw AppInfoError.formatChanged("entry \(appID): a key index is cut off at byte \(position)")
            }
            let key = try AppInfoFile.u32(bytes, position)
            position += 4
            guard Int(key) < strings.count else {
                throw AppInfoError.formatChanged("entry \(appID): key index \(key) is outside the string table of \(strings.count)")
            }
            switch type {
            case 0x00:
                nodes.append(AppInfoNode(type: type, key: key, value: .map(try parseMap(&position, end: end, depth: depth + 1, appID: appID))))
            case 0x01:
                guard let zero = bytes[position..<end].firstIndex(of: 0) else {
                    throw AppInfoError.formatChanged("entry \(appID): a string is not terminated before the entry ends")
                }
                nodes.append(AppInfoNode(type: type, key: key, value: .string(Array(bytes[position..<zero]))))
                position = zero + 1
            case 0x02, 0x03, 0x04, 0x06:
                guard position + 4 <= end else { throw AppInfoError.formatChanged("entry \(appID): a number is cut off at byte \(position)") }
                nodes.append(AppInfoNode(type: type, key: key, value: .fixed(Array(bytes[position..<(position + 4)]))))
                position += 4
            case 0x07, 0x0A:
                guard position + 8 <= end else { throw AppInfoError.formatChanged("entry \(appID): a number is cut off at byte \(position)") }
                nodes.append(AppInfoNode(type: type, key: key, value: .fixed(Array(bytes[position..<(position + 8)]))))
                position += 8
            default:
                throw AppInfoError.formatChanged(String(format: "entry %u: unknown value type 0x%02x at byte %d", appID, type, position - 5))
            }
        }
    }

    /// The bytes of a tree, exactly as the client writes them.
    public static func serialize(_ nodes: [AppInfoNode]) -> [UInt8] {
        var out: [UInt8] = []
        append(nodes, to: &out)
        return out
    }

    private static func append(_ nodes: [AppInfoNode], to out: inout [UInt8]) {
        for node in nodes {
            out.append(node.type)
            out += littleEndian(node.key)
            switch node.value {
            case .map(let children): append(children, to: &out)
            case .string(let text):
                out += text
                out.append(0)
            case .fixed(let raw): out += raw
            }
        }
        out.append(0x08)
    }

    /// True when reading an entry's key-values and writing them again gives the same bytes.
    public func roundTrips(_ entry: Entry) -> Bool {
        guard let nodes = try? tree(of: entry) else { return false }
        return AppInfoFile.serialize(nodes) == Array(bytes[entry.keyValues])
    }

    /// The file with the key-values of one entry exchanged. Changed: that entry's key-values, its
    /// size field, its binary SHA-1 and the string-table offset of the file header. Everything
    /// else, the entry's text SHA-1 and change number included, is copied byte for byte.
    public func replacingKeyValues(of appID: UInt32, with keyValues: [UInt8]) throws -> [UInt8] {
        guard let entry = entry(appID) else { throw AppInfoError.noEntry(appID) }
        let growth = keyValues.count - entry.keyValues.count
        let newSize = entry.size + growth
        guard newSize > 0, newSize <= Int(UInt32.max) else {
            throw AppInfoError.formatChanged("entry \(appID) would get the size \(newSize)")
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + max(0, growth))
        out += bytes[0..<entry.offset]
        var header = Array(bytes[entry.offset..<(entry.offset + AppInfoFile.entryHeaderLength)])
        header.replaceSubrange(4..<8, with: AppInfoFile.littleEndian(UInt32(newSize)))
        header.replaceSubrange(48..<68, with: Array(Insecure.SHA1.hash(data: Data(keyValues))))
        out += header
        out += keyValues
        out += bytes[entry.range.upperBound...]
        out.replaceSubrange(8..<16, with: AppInfoFile.littleEndian(Int64(stringTableOffset + growth)))
        return out
    }
}

/// The edit that makes app 431960 launchable on macOS in the client's eyes, and its exact undo.
public enum AppInfoRowPatch {
    public static let appID: UInt32 = 431_960
    static let macOSList = "macos"
    static let extendedValue = "macos64,macosapplesilicon"
    public static let launchDescription = "Wallpaper Engine"

    /// What a patch added, so that the undo removes exactly that and nothing Valve wrote.
    public struct Record: Codable, Sendable, Equatable {
        /// The change number of the entry the patch was written into.
        public var changeNumber: UInt32
        /// True when `,macos` was appended to `common/oslist`.
        public var addedOSList: Bool
        /// True when `common/osextended` was inserted.
        public var addedOSExtended: Bool
        /// The number the launch entry got.
        public var launchKey: String

        public init(changeNumber: UInt32, addedOSList: Bool, addedOSExtended: Bool, launchKey: String) {
            self.changeNumber = changeNumber
            self.addedOSList = addedOSList
            self.addedOSExtended = addedOSExtended
            self.launchKey = launchKey
        }
    }

    // The places of the entry, as indexes into the tree. A missing place is a changed format.
    private struct Places {
        var appinfo: Int
        var common: Int
        var config: Int
        var launch: Int
        var oslist: Int
        var osextended: Int?
    }

    private static func index(of name: String, in nodes: [AppInfoNode], _ file: AppInfoFile) -> Int? {
        nodes.firstIndex { file.keyName($0.key) == name }
    }

    private static func checkedTree(_ file: AppInfoFile) throws -> (entry: AppInfoFile.Entry, tree: [AppInfoNode]) {
        guard let entry = file.entry(appID) else { throw AppInfoError.noEntry(appID) }
        guard file.computedBinarySHA1(of: entry) == entry.binarySHA1 else {
            throw AppInfoError.formatChanged("entry \(appID): the stored binary SHA-1 is not the SHA-1 of its key-values")
        }
        let tree = try file.tree(of: entry)
        guard AppInfoFile.serialize(tree) == Array(file.bytes[entry.keyValues]) else {
            throw AppInfoError.formatChanged("entry \(appID): its key-values do not survive reading and writing unchanged")
        }
        return (entry, tree)
    }

    private static func places(_ tree: [AppInfoNode], _ file: AppInfoFile) throws -> Places {
        func missing(_ what: String) -> AppInfoError { .formatChanged("entry \(appID): no \(what)") }
        guard let appinfo = index(of: "appinfo", in: tree, file), let root = tree[appinfo].children else { throw missing("appinfo section") }
        guard let common = index(of: "common", in: root, file), let commonNodes = root[common].children else { throw missing("common section") }
        guard let config = index(of: "config", in: root, file), let configNodes = root[config].children else { throw missing("config section") }
        guard let launch = index(of: "launch", in: configNodes, file), configNodes[launch].children != nil else { throw missing("config/launch section") }
        guard let oslist = index(of: "oslist", in: commonNodes, file), commonNodes[oslist].text != nil else { throw missing("common/oslist text") }
        let osextended = index(of: "osextended", in: commonNodes, file)
        if let osextended, commonNodes[osextended].text == nil { throw missing("text in common/osextended") }
        return Places(appinfo: appinfo, common: common, config: config, launch: launch, oslist: oslist, osextended: osextended)
    }

    private static func tokens(_ text: String) -> [String] {
        text.split(separator: ",", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// True for a launch entry that names `executable` and is meant for macOS.
    private static func isOurLaunch(_ node: AppInfoNode, executable: String, _ file: AppInfoFile) -> Bool {
        guard let fields = node.children,
              let exe = index(of: "executable", in: fields, file), fields[exe].text == executable,
              let config = index(of: "config", in: fields, file), let configFields = fields[config].children,
              let oslist = index(of: "oslist", in: configFields, file), let list = configFields[oslist].text else { return false }
        return tokens(list).contains(macOSList)
    }

    /// The change number of the entry and whether it has a macOS launch entry for `executable`.
    public static func state(of file: AppInfoFile, executable: String) throws -> (changeNumber: UInt32, patched: Bool) {
        let (entry, tree) = try checkedTree(file)
        let place = try places(tree, file)
        let launch = tree[place.appinfo].children![place.config].children![place.launch].children!
        return (entry.changeNumber, launch.contains { isOurLaunch($0, executable: executable, file) })
    }

    /// The patched file, or nil when the entry is patched already.
    ///
    /// Adds `,macos` to `common/oslist` when missing, sets `common/osextended` when absent, and
    /// appends a launch entry under the next free number. Every key must already be in the string
    /// table: the table is never touched.
    public static func patch(_ file: AppInfoFile, executable: String, description: String = launchDescription) throws -> (bytes: [UInt8], record: Record)? {
        let (entry, original) = try checkedTree(file)
        var tree = original
        let place = try places(tree, file)
        var root = tree[place.appinfo].children!
        var common = root[place.common].children!
        var config = root[place.config].children!
        var launch = config[place.launch].children!
        if launch.contains(where: { isOurLaunch($0, executable: executable, file) }) { return nil }

        func key(_ name: String) throws -> UInt32 {
            guard let index = file.keyIndex(name) else {
                throw AppInfoError.formatChanged("the key \"\(name)\" is not in the string table; the patch never adds a key")
            }
            return index
        }
        let numbers = launch.compactMap { file.keyName($0.key).flatMap { UInt32($0) } }
        let launchKey = String((numbers.max().map { $0 + 1 }) ?? 0)
        let executableKey = try key("executable"), typeKey = try key("type"), configKey = try key("config")
        let oslistKey = try key("oslist"), descriptionKey = try key("description"), numberKey = try key(launchKey)

        var record = Record(changeNumber: entry.changeNumber, addedOSList: false, addedOSExtended: false, launchKey: launchKey)
        let list = common[place.oslist].text ?? ""
        if !tokens(list).contains(macOSList) {
            common[place.oslist].value = .string(Array((list.isEmpty ? macOSList : list + "," + macOSList).utf8))
            record.addedOSList = true
        }
        if place.osextended == nil {
            common.insert(AppInfoNode(type: 0x01, key: try key("osextended"), value: .string(Array(extendedValue.utf8))), at: place.oslist + 1)
            record.addedOSExtended = true
        }
        launch.append(AppInfoNode(type: 0x00, key: numberKey, value: .map([
            AppInfoNode(type: 0x01, key: executableKey, value: .string(Array(executable.utf8))),
            AppInfoNode(type: 0x01, key: typeKey, value: .string(Array("default".utf8))),
            AppInfoNode(type: 0x00, key: configKey, value: .map([
                AppInfoNode(type: 0x01, key: oslistKey, value: .string(Array(macOSList.utf8))),
            ])),
            AppInfoNode(type: 0x01, key: descriptionKey, value: .string(Array(description.utf8))),
        ])))

        config[place.launch].value = .map(launch)
        root[place.common].value = .map(common)
        root[place.config].value = .map(config)
        tree[place.appinfo].value = .map(root)
        return (try file.replacingKeyValues(of: appID, with: AppInfoFile.serialize(tree)), record)
    }

    /// What a patch written over `file` adds: `file` is the application cache as it was before a
    /// patch (a backup). Nil when the file has no entry, cannot be read as expected, or carries
    /// the patch already. Lets the undo be exact when the record of the patch is lost.
    public static func record(forPatchOver file: AppInfoFile, executable: String) -> Record? {
        guard let (entry, tree) = try? checkedTree(file), let place = try? places(tree, file),
              let root = tree[place.appinfo].children, let common = root[place.common].children,
              let launch = root[place.config].children?[place.launch].children,
              !launch.contains(where: { isOurLaunch($0, executable: executable, file) }) else { return nil }
        let numbers = launch.compactMap { file.keyName($0.key).flatMap { UInt32($0) } }
        return Record(changeNumber: entry.changeNumber, addedOSList: !tokens(common[place.oslist].text ?? "").contains(macOSList),
                      addedOSExtended: place.osextended == nil, launchKey: String((numbers.max().map { $0 + 1 }) ?? 0))
    }

    /// The file without the patch, or nil when the entry has no launch entry of ours.
    ///
    /// With the record of the patch that was written into this very entry (same change number),
    /// exactly what that patch added is removed. Without it (a patch made by hand, or a lost
    /// record) the launch entry goes, and `osextended` goes only where it is exactly what a patch
    /// writes (our value, directly behind `oslist`). `common/oslist` is then left as it is:
    /// nothing says whether its `macos` was Valve's or a patch's, and what Valve wrote is never
    /// taken away. (`SteamRowGate` makes a record from its backup of before the patch, when it
    /// has one, so that this rule is the last resort.)
    public static func unpatch(_ file: AppInfoFile, executable: String, record: Record?) throws -> [UInt8]? {
        let (entry, original) = try checkedTree(file)
        var tree = original
        let place = try places(tree, file)
        var root = tree[place.appinfo].children!
        var common = root[place.common].children!
        var config = root[place.config].children!
        var launch = config[place.launch].children!
        guard launch.contains(where: { isOurLaunch($0, executable: executable, file) }) else { return nil }
        launch.removeAll { isOurLaunch($0, executable: executable, file) }

        let list = common[place.oslist].text ?? ""
        let extendedIsOurs = place.osextended.map { common[$0].text == extendedValue } ?? false
        let removeExtended: Bool
        var removeFromList: Bool
        if let record, record.changeNumber == entry.changeNumber {
            removeExtended = record.addedOSExtended && extendedIsOurs
            removeFromList = record.addedOSList
        } else {
            removeExtended = extendedIsOurs && place.osextended == place.oslist + 1
            removeFromList = false
        }
        // The patch appended exactly this text; only exactly this text is taken away again.
        let suffix = "," + macOSList
        removeFromList = removeFromList && (list.hasSuffix(suffix) || list == macOSList)
        if removeFromList {
            common[place.oslist].value = .string(Array((list == macOSList ? "" : String(list.dropLast(suffix.count))).utf8))
        }
        if removeExtended, let index = place.osextended {
            common.remove(at: index)
        }

        config[place.launch].value = .map(launch)
        root[place.common].value = .map(common)
        root[place.config].value = .map(config)
        tree[place.appinfo].value = .map(root)
        return try file.replacingKeyValues(of: appID, with: AppInfoFile.serialize(tree))
    }
}
