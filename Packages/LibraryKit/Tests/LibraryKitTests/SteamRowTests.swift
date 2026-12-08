import CryptoKit
import Foundation
import Testing
@testable import LibraryKit

// The row helper: the application cache reader and writer, the patch and its undo, the write gate
// with its backups, launcher and interlock, and the command line. Everything is synthetic: the
// application cache files are built here from invented apps, a string table and both SHA-1s; the
// Steam roots are temporary folders. No test reads or writes a real Steam folder.

/// Builds application cache files in format 29.
struct SyntheticAppInfo {
    var strings: [String] = [
        "appinfo", "appid", "common", "name", "type", "oslist", "osextended", "osarch", "config", "installdir", "launch",
        "0", "1", "2", "3", "executable", "arguments", "description", "extended", "developer", "depots", "maxsize", "ratio", "big",
    ]

    func key(_ name: String) -> UInt32 { UInt32(strings.firstIndex(of: name)!) }

    func text(_ name: String, _ value: String) -> AppInfoNode { AppInfoNode(type: 0x01, key: key(name), value: .string(Array(value.utf8))) }
    func map(_ name: String, _ children: [AppInfoNode]) -> AppInfoNode { AppInfoNode(type: 0x00, key: key(name), value: .map(children)) }
    func int(_ name: String, _ value: UInt32) -> AppInfoNode { AppInfoNode(type: 0x02, key: key(name), value: .fixed(AppInfoFile.littleEndian(value))) }
    func float(_ name: String, _ raw: UInt32) -> AppInfoNode { AppInfoNode(type: 0x03, key: key(name), value: .fixed(AppInfoFile.littleEndian(raw))) }
    func uint64(_ name: String, _ value: Int64) -> AppInfoNode { AppInfoNode(type: 0x07, key: key(name), value: .fixed(AppInfoFile.littleEndian(value))) }

    /// One entry: header with invented state, token and text SHA-1, the binary SHA-1 computed.
    func entry(appID: UInt32, change: UInt32, tree: [AppInfoNode]) -> [UInt8] {
        let keyValues = AppInfoFile.serialize(tree)
        var bytes = AppInfoFile.littleEndian(appID)
        bytes += AppInfoFile.littleEndian(UInt32(60 + keyValues.count))
        bytes += AppInfoFile.littleEndian(UInt32(2))                       // info state
        bytes += AppInfoFile.littleEndian(UInt32(1_700_000_000) + appID)   // last updated
        bytes += AppInfoFile.littleEndian(Int64(appID) * 7919)             // access token
        bytes += (0..<20).map { UInt8(truncatingIfNeeded: Int(appID) &* 31 &+ $0 * 7) }   // text SHA-1: never recomputed
        bytes += AppInfoFile.littleEndian(change)
        bytes += Array(Insecure.SHA1.hash(data: Data(keyValues)))
        bytes += keyValues
        return bytes
    }

    func file(_ entries: [[UInt8]]) -> [UInt8] {
        var body: [UInt8] = []
        for entry in entries { body += entry }
        body += AppInfoFile.littleEndian(UInt32(0))
        var bytes = AppInfoFile.littleEndian(AppInfoFile.magic) + AppInfoFile.littleEndian(UInt32(1))
        bytes += AppInfoFile.littleEndian(Int64(16 + body.count))
        bytes += body
        bytes += AppInfoFile.littleEndian(UInt32(strings.count))
        for string in strings { bytes += Array(string.utf8) + [0] }
        return bytes
    }

    /// An invented application shaped like a Windows-only one with two launch entries.
    func wallpaperTree(oslist: String = "windows", extended: String? = nil) -> [AppInfoNode] {
        var common = [text("name", "Invented Wallpaper Program"), text("type", "Application"), text("oslist", oslist)]
        if let extended { common.append(text("osextended", extended)) }
        common.append(text("developer", "Nobody"))
        return [map("appinfo", [
            int("appid", 431_960),
            map("common", common),
            map("extended", [text("developer", "Nobody"), int("ratio", 3)]),
            map("config", [
                text("installdir", "wallpaper_engine"),
                map("launch", [
                    map("0", [text("executable", "starter.exe"), text("arguments", "-run main64.exe"), text("type", "default"),
                              map("config", [text("oslist", "windows"), int("osarch", 64)]), text("description", "Invented")]),
                    map("1", [text("executable", "starter.exe"), text("type", "option1"),
                              map("config", [text("oslist", "windows")]), text("description", "Invented (32-bit)")]),
                ]),
            ]),
            map("depots", [map("1", [uint64("maxsize", 123_456_789_012)])]),
        ])]
    }

    func otherTree(_ appID: UInt32) -> [AppInfoNode] {
        [map("appinfo", [
            int("appid", appID),
            map("common", [text("name", "Invented Game \(appID)"), text("type", "Game"), text("oslist", "windows,macos,linux"), float("ratio", 0x3FC0_0000)]),
            map("config", [text("installdir", "game\(appID)"), map("launch", [map("0", [text("executable", "game.exe")])])]),
            map("depots", [map("0", [uint64("maxsize", Int64(appID) * 1000), uint64("big", -1)])]),
        ])]
    }

    /// Several invented apps around entry 431960.
    func standardFile(wallpaper: [AppInfoNode]? = nil) -> [UInt8] {
        file([entry(appID: 10, change: 111, tree: otherTree(10)),
              entry(appID: 431_960, change: 40_000_001, tree: wallpaper ?? wallpaperTree()),
              entry(appID: 999_000, change: 222, tree: otherTree(999_000)),
              entry(appID: 4_000_000, change: 333, tree: otherTree(4_000_000))])
    }
}

/// A temporary Steam root with the row installed, for the write gate.
struct FakeRowSteam {
    let scratch: Scratch
    let root: URL
    let support: URL

    init(_ scratch: Scratch, installed: Bool = true, appInfo: [UInt8]? = SyntheticAppInfo().standardFile()) {
        self.scratch = scratch
        root = scratch.sub("Steam")
        support = scratch.sub("support")
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("appcache"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("steamapps/common/wallpaper_engine"), withIntermediateDirectories: true)
        if let appInfo { write(Data(appInfo), to: appInfoURL) }
        writeManifest(stateFlags: installed ? 4 : 2)
        write("TOKEN-MUST-NOT-BE-READ", to: root.appendingPathComponent("config/config.vdf"))
    }

    var appInfoURL: URL { root.appendingPathComponent("appcache/appinfo.vdf") }
    var launcherURL: URL { root.appendingPathComponent("steamapps/common/wallpaper_engine/launch-driftglass.sh") }
    var backups: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent("steam-backup").path)) ?? []).filter { $0.hasSuffix(".vdf") }.sorted() }

    func writeManifest(stateFlags: Int, installDir: String = "wallpaper_engine") {
        write("\"AppState\"\n{\n\t\"appid\"\t\t\"431960\"\n\t\"StateFlags\"\t\t\"\(stateFlags)\"\n\t\"installdir\"\t\t\"\(installDir)\"\n\t\"buildid\"\t\t\"1000\"\n\t\"LastOwner\"\t\t\"99999999\"\n}\n",
              to: root.appendingPathComponent("steamapps/appmanifest_431960.acf"))
    }

    func gate(running: Bool = false, real: Bool = false, allowReal: Bool = false, now: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> SteamRowGate {
        var configuration = SteamRowGate.Configuration(steamRoot: root, supportDirectory: support, bundle: URL(fileURLWithPath: "/Applications/Invented.app"))
        configuration.realSteamRoot = real ? root : scratch.sub("not-the-real-root")
        configuration.allowRealRoot = allowReal
        configuration.steamIsRunning = { running }
        configuration.now = { now }
        return SteamRowGate(configuration)
    }

    /// Every file below the root with its bytes: what "nothing was written" is checked against.
    func everything() -> [String: Data] {
        var found: [String: Data] = [:]
        for entry in (try? FileTree.snapshot(root: root.path))?.entries ?? [] where entry.kind == .file {
            found[entry.path] = (try? Data(contentsOf: root.appendingPathComponent(entry.path))) ?? Data()
        }
        return found
    }
}

@Suite struct AppInfoFormatTests {
    @Test func aSyntheticFileIsReadEntryByEntryAndEveryEntryRoundTrips() throws {
        let synthetic = SyntheticAppInfo()
        let bytes = synthetic.standardFile()
        let file = try AppInfoFile(bytes: bytes)
        #expect(file.universe == 1 && file.entries.map(\.appID) == [10, 431_960, 999_000, 4_000_000])
        #expect(file.strings.count == synthetic.strings.count && file.keyName(synthetic.key("launch")) == "launch")
        #expect(file.entriesWithWrongDigest().isEmpty)
        for entry in file.entries {
            #expect(file.roundTrips(entry), "entry \(entry.appID)")
            #expect(entry.range.upperBound <= file.terminatorOffset)
        }
        #expect(file.entries[1].changeNumber == 40_000_001 && file.entries[0].changeNumber == 111)
        #expect(file.terminatorOffset + 4 == file.stringTableOffset)
        // Putting an entry's own key-values back gives the file itself.
        let entry = try #require(file.entry(431_960))
        #expect(try file.replacingKeyValues(of: 431_960, with: Array(bytes[entry.keyValues])) == bytes)
        let tree = try file.tree(of: entry)
        #expect(tree.count == 1 && tree[0].children?.count == 5)
    }

    @Test func aWrongMagicATruncatedFileAndABrokenEntryAreAChangedFormat() throws {
        let bytes = SyntheticAppInfo().standardFile()
        func refused(_ bytes: [UInt8]) -> Bool {
            do {
                _ = try AppInfoFile(bytes: bytes)
                return false
            } catch AppInfoError.formatChanged {
                return true
            } catch {
                return false
            }
        }
        var older = bytes
        older[0] = 0x28          // the format before 29
        #expect(refused(older))
        #expect(refused([]) && refused(Array(bytes[0..<10])))
        // Cut anywhere: in the entries, in the string table, in its last string.
        for length in [16, 40, 200, bytes.count / 2, bytes.count - 30, bytes.count - 1] {
            #expect(refused(Array(bytes[0..<length])), "cut at \(length)")
        }
        // A value type this code does not know is a changed format for that entry only.
        let synthetic = SyntheticAppInfo()
        var tree = synthetic.wallpaperTree()
        var root = tree[0].children!
        root.append(AppInfoNode(type: 0x05, key: synthetic.key("name"), value: .fixed([1, 2, 3, 4])))
        tree[0].value = .map(root)
        let odd = try AppInfoFile(bytes: synthetic.standardFile(wallpaper: tree))
        let oddEntry = try #require(odd.entry(431_960)), plainEntry = try #require(odd.entry(10))
        #expect(!odd.roundTrips(oddEntry) && odd.roundTrips(plainEntry))
        #expect(throws: AppInfoError.self) { _ = try AppInfoRowPatch.patch(odd, executable: "launch-driftglass.sh") }
    }

    @Test func thePatchChangesTheEntryAndTheOffsetAndNothingElse() throws {
        let synthetic = SyntheticAppInfo()
        let bytes = synthetic.standardFile()
        let file = try AppInfoFile(bytes: bytes)
        let before = try #require(file.entry(431_960))
        #expect(try AppInfoRowPatch.state(of: file, executable: "launch-driftglass.sh").patched == false)
        let patched = try #require(try AppInfoRowPatch.patch(file, executable: "launch-driftglass.sh"))
        #expect(patched.record == AppInfoRowPatch.Record(changeNumber: 40_000_001, addedOSList: true, addedOSExtended: true, launchKey: "2"))
        let result = try AppInfoFile(bytes: patched.bytes)
        let after = try #require(result.entry(431_960))
        let growth = after.size - before.size
        #expect(growth > 0 && patched.bytes.count == bytes.count + growth)

        // Before the entry: identical but for the eight bytes of the string-table offset.
        #expect(Array(patched.bytes[0..<8]) == Array(bytes[0..<8]))
        #expect(Array(patched.bytes[16..<before.offset]) == Array(bytes[16..<before.offset]))
        #expect(result.stringTableOffset == file.stringTableOffset + growth)
        // After the entry: identical, shifted (the other entries, the terminator, the string table).
        #expect(Array(patched.bytes[after.range.upperBound...]) == Array(bytes[before.range.upperBound...]))
        // Inside the entry's header only the size and the binary SHA-1 differ.
        let oldHeader = Array(bytes[before.offset..<(before.offset + 68)]), newHeader = Array(patched.bytes[after.offset..<(after.offset + 68)])
        #expect(Array(oldHeader[0..<4]) == Array(newHeader[0..<4]) && Array(oldHeader[8..<48]) == Array(newHeader[8..<48]))
        #expect(after.textSHA1 == before.textSHA1 && after.changeNumber == before.changeNumber && after.infoState == before.infoState && after.lastUpdated == before.lastUpdated)
        #expect(after.binarySHA1 != before.binarySHA1 && after.binarySHA1 == result.computedBinarySHA1(of: after))
        #expect(result.entriesWithWrongDigest().isEmpty && result.strings == file.strings)
        for (old, new) in zip(file.entries, result.entries) where old.appID != 431_960 {
            #expect(Array(bytes[old.range]) == Array(patched.bytes[new.range]))
        }

        // What the entry says now.
        let tree = try result.tree(of: after)
        func child(_ nodes: [AppInfoNode], _ name: String) -> AppInfoNode? { nodes.first { result.keyName($0.key) == name } }
        let root = try #require(tree[0].children)
        let common = try #require(child(root, "common")?.children)
        #expect(child(common, "oslist")?.text == "windows,macos" && child(common, "osextended")?.text == "macos64,macosapplesilicon")
        #expect(common.map { result.keyName($0.key) } == ["name", "type", "oslist", "osextended", "developer"])
        let config = try #require(child(root, "config")?.children)
        let launch = try #require(child(config, "launch")?.children)
        #expect(launch.map { result.keyName($0.key) } == ["0", "1", "2"])
        let ours = try #require(launch.last?.children)
        #expect(ours.map { result.keyName($0.key) } == ["executable", "type", "config", "description"])
        #expect(child(ours, "executable")?.text == "launch-driftglass.sh" && child(ours, "type")?.text == "default" && child(ours, "description")?.text == "Wallpaper Engine")
        let ourConfig = try #require(child(ours, "config")?.children)
        #expect(child(ourConfig, "oslist")?.text == "macos")
        let stateAfter = try AppInfoRowPatch.state(of: result, executable: "launch-driftglass.sh")
        #expect(stateAfter.changeNumber == 40_000_001 && stateAfter.patched)

        // Patching twice is patching once.
        #expect(try AppInfoRowPatch.patch(result, executable: "launch-driftglass.sh") == nil)
        // The undo gives the original bytes with the record, and with a record made from the file of before.
        #expect(try AppInfoRowPatch.unpatch(result, executable: "launch-driftglass.sh", record: patched.record) == bytes)
        #expect(AppInfoRowPatch.record(forPatchOver: file, executable: "launch-driftglass.sh") == patched.record)
        #expect(AppInfoRowPatch.record(forPatchOver: result, executable: "launch-driftglass.sh") == nil)
        // Without any record the launch entry and the patch's osextended go; oslist is left alone,
        // because nothing says whose its macos is.
        let bare = try AppInfoFile(bytes: try #require(try AppInfoRowPatch.unpatch(result, executable: "launch-driftglass.sh", record: nil)))
        let bareEntry = try #require(bare.entry(431_960))
        let bareCommon = try #require(try bare.tree(of: bareEntry)[0].children?.first { bare.keyName($0.key) == "common" }?.children)
        #expect(bareCommon.map { bare.keyName($0.key) } == ["name", "type", "oslist", "developer"])
        #expect(bareCommon.first { bare.keyName($0.key) == "oslist" }?.text == "windows,macos")
        #expect(try AppInfoRowPatch.state(of: bare, executable: "launch-driftglass.sh").patched == false && bare.entriesWithWrongDigest().isEmpty)
        #expect(try AppInfoRowPatch.unpatch(file, executable: "launch-driftglass.sh", record: nil) == nil)
    }

    @Test func thePatchAddsOnlyWhatIsMissingAndTheUndoTakesOnlyThatAway() throws {
        let synthetic = SyntheticAppInfo()
        // Valve's own record already says macOS, with its own extended list: only the launch entry is ours.
        let bytes = synthetic.standardFile(wallpaper: synthetic.wallpaperTree(oslist: "windows,macos", extended: "macos64"))
        let file = try AppInfoFile(bytes: bytes)
        let patched = try #require(try AppInfoRowPatch.patch(file, executable: "launch-driftglass.sh"))
        #expect(!patched.record.addedOSList && !patched.record.addedOSExtended && patched.record.launchKey == "2")
        let result = try AppInfoFile(bytes: patched.bytes)
        #expect(try AppInfoRowPatch.unpatch(result, executable: "launch-driftglass.sh", record: patched.record) == bytes)
        #expect(try AppInfoRowPatch.unpatch(result, executable: "launch-driftglass.sh", record: nil) == bytes)

        // The record of another change number is not believed.
        let plain = try AppInfoFile(bytes: synthetic.standardFile())
        let again = try #require(try AppInfoRowPatch.patch(plain, executable: "launch-driftglass.sh"))
        var stale = again.record
        stale.changeNumber = 5
        stale.addedOSList = false
        stale.addedOSExtended = false
        let undone = try #require(try AppInfoRowPatch.unpatch(try AppInfoFile(bytes: again.bytes), executable: "launch-driftglass.sh", record: stale))
        #expect(undone != plain.bytes && undone.count == plain.bytes.count + ",macos".utf8.count)
    }

    @Test func aKeyMissingFromTheStringTableIsAChangedFormat() throws {
        // (the invented entry itself uses every other key the patch needs)
        for missing in ["osextended", "2"] {
            var synthetic = SyntheticAppInfo()
            synthetic.strings.removeAll { $0 == missing }
            let file = try AppInfoFile(bytes: synthetic.standardFile())
            do {
                _ = try AppInfoRowPatch.patch(file, executable: "launch-driftglass.sh")
                Issue.record("patched without the key \(missing)")
            } catch AppInfoError.formatChanged(let what) {
                #expect(what.contains("\"\(missing)\""))
            }
        }
        // No entry for the app at all.
        let synthetic = SyntheticAppInfo()
        let without = try AppInfoFile(bytes: synthetic.file([synthetic.entry(appID: 10, change: 1, tree: synthetic.otherTree(10))]))
        #expect(throws: AppInfoError.noEntry(431_960)) { _ = try AppInfoRowPatch.patch(without, executable: "launch-driftglass.sh") }
    }
}

@Suite struct SteamRowGateTests {
    @Test func patchWritesTheLauncherAndTheEntryKeepsABackupAndIsIdempotent() throws {
        let scratch = Scratch("row")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let original = try Data(contentsOf: steam.appInfoURL)
        let gate = steam.gate()
        let status = gate.status()
        #expect(status == SteamRowReport(installed: true, patched: false, steamRunning: false, changeNumber: 40_000_001, launcher: .missing, result: .ok, detail: nil, backup: nil))

        let first = gate.patch()
        #expect(first.result == .patched && first.patched && first.launcher == .written && first.exitCode == 0 && first.changeNumber == 40_000_001)
        let backup = try #require(first.backup)
        #expect(backup == steam.support.appendingPathComponent("steam-backup/appinfo-20270115T080000Z-40000001.vdf").path)
        #expect(try Data(contentsOf: URL(fileURLWithPath: backup)) == original)
        let patched = try Data(contentsOf: steam.appInfoURL)
        let expected = try #require(try AppInfoRowPatch.patch(try AppInfoFile(data: original), executable: "launch-driftglass.sh"))
        #expect(patched == Data(expected.bytes))
        // The launcher: executable, with the bundle's path, and nothing else new in the Steam folder.
        let launcher = try #require(readText(steam.launcherURL))
        #expect(launcher == SteamRowGate.launcherText(bundle: "/Applications/Invented.app"))
        #expect(try (FileManager.default.attributesOfItem(atPath: steam.launcherURL.path)[.posixPermissions] as? NSNumber)?.intValue == 0o755)
        #expect(Set(steam.everything().keys) == ["appcache/appinfo.vdf", "config/config.vdf", "steamapps/appmanifest_431960.acf", "steamapps/common/wallpaper_engine/launch-driftglass.sh"])

        // Twice is once: nothing is written, no second backup, also while a client runs.
        let second = gate.patch()
        #expect(second.result == .already && second.patched && second.launcher == .present && second.backup == nil && second.exitCode == 0)
        #expect(steam.gate(running: true).patch().result == .already)
        #expect(try Data(contentsOf: steam.appInfoURL) == patched && steam.backups.count == 1)
        #expect(gate.status().patched)

        // The undo restores the original bytes and takes the launcher away.
        let undone = steam.gate(now: Date(timeIntervalSince1970: 1_800_000_060)).unpatch()
        #expect(undone.result == .unpatched && !undone.patched && undone.launcher == .missing && undone.backup != nil)
        #expect(try Data(contentsOf: steam.appInfoURL) == original && !exists(steam.launcherURL))
        #expect(steam.backups.count == 2)
        #expect(gate.unpatch().result == .already)
        #expect(Set(steam.everything().keys) == ["appcache/appinfo.vdf", "config/config.vdf", "steamapps/appmanifest_431960.acf"])
    }

    @Test func nothingIsWrittenWhenThePatchIsRefused() throws {
        let synthetic = SyntheticAppInfo()
        var wrongMagic = synthetic.standardFile()
        wrongMagic[0] = 0x28
        var withoutKey = SyntheticAppInfo()
        withoutKey.strings.removeAll { $0 == "osextended" }
        let whole = synthetic.standardFile()
        let cases: [(name: String, bytes: [UInt8]?, running: Bool, installed: Bool, result: SteamRowReport.Result, exit: Int32)] = [
            ("wrong magic", wrongMagic, false, true, .formatChanged, 5),
            ("key missing", withoutKey.standardFile(), false, true, .formatChanged, 5),
            ("truncated", Array(whole[0..<(whole.count - 40)]), false, true, .formatChanged, 5),
            ("steam runs", whole, true, true, .steamRunning, 3),
            ("not installed", whole, false, false, .notInstalled, 4),
            ("no file", nil, false, true, .failed, 1),
        ]
        for item in cases {
            let scratch = Scratch("row")
            defer { scratch.remove() }
            let steam = FakeRowSteam(scratch, installed: item.installed, appInfo: item.bytes)
            // The launcher is there already, so that "nothing written" covers every file.
            write(SteamRowGate.launcherText(bundle: "/Applications/Invented.app"), to: steam.launcherURL)
            let before = steam.everything()
            let report = steam.gate(running: item.running).patch()
            #expect(report.result == item.result && report.exitCode == item.exit && report.backup == nil && report.detail != nil, "\(item.name): \(report)")
            #expect(steam.everything() == before, "\(item.name)")
            #expect(steam.backups.isEmpty, "\(item.name)")
            // The undo is refused in the same way where it has something to do.
            if item.name == "steam runs" || item.name == "wrong magic" {
                let undone = steam.gate(running: item.running).unpatch()
                #expect(undone.result == item.result && steam.everything() == before, "\(item.name): \(undone)")
            }
        }
    }

    @Test func aRunningClientKeepsThePatchOutButNotTheLauncher() throws {
        let scratch = Scratch("row")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let original = try Data(contentsOf: steam.appInfoURL)
        let report = steam.gate(running: true).patch()
        #expect(report.result == .steamRunning && report.steamRunning && !report.patched && report.launcher == .written && report.exitCode == 3)
        #expect(try Data(contentsOf: steam.appInfoURL) == original && steam.backups.isEmpty && exists(steam.launcherURL))
        // An older launcher text (the hand-made one of 2026-12-02) is replaced by the helper's.
        write("#!/bin/sh\nexec /usr/bin/open -W -a /Applications/Invented.app\n", to: steam.launcherURL)
        let next = steam.gate().patch()
        #expect(next.result == .patched && next.launcher == .written)
        #expect(readText(steam.launcherURL) == SteamRowGate.launcherText(bundle: "/Applications/Invented.app"))
    }

    @Test func theRealSteamFolderIsWrittenOnlyThroughTheInterlock() throws {
        let scratch = Scratch("row")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let before = steam.everything()
        // This root plays the account's Steam folder (the real one is never touched by a test).
        let refused = steam.gate(real: true).patch()
        #expect(refused.result == .failed && refused.exitCode == 1 && refused.detail?.contains("interlock") == true)
        #expect(steam.gate(real: true).unpatch().result == .failed)
        #expect(steam.everything() == before && steam.backups.isEmpty)
        // Reading stays possible.
        #expect(steam.gate(real: true).status().result == .ok)
        #expect(steam.gate(real: true, allowReal: true).patch().result == .patched)

        #expect(SteamRowCommand.isInstalledHelper("/Applications/Invented.app/Contents/Helpers/driftglass-steamrow"))
        for other in ["/Applications/Invented.app/Contents/MacOS/driftglass-steamrow", "/Users/someone/build/Invented.app/Contents/Helpers/driftglass-steamrow",
                      "/Applications/Folder/Invented.app/Contents/Helpers/driftglass-steamrow", "/tmp/driftglass-steamrow", ""] {
            #expect(!SteamRowCommand.isInstalledHelper(other), "\(other)")
        }
    }

    @Test func theLastThreeBackupsAreKept() throws {
        let scratch = Scratch("row")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        var moment = 1_800_000_000.0
        var made: [String] = []
        for _ in 0..<3 {
            let patched = steam.gate(now: Date(timeIntervalSince1970: moment)).patch()
            let undone = steam.gate(now: Date(timeIntervalSince1970: moment + 1)).unpatch()
            #expect(patched.result == .patched && undone.result == .unpatched)
            made += [patched.backup, undone.backup].compactMap { $0.map { ($0 as NSString).lastPathComponent } }
            moment += 100
        }
        #expect(made.count == 6 && Set(made).count == 6)
        #expect(steam.backups == Array(made.sorted().suffix(3)))
        // Two writes within one second do not share a name.
        let fixed = Date(timeIntervalSince1970: moment)
        let one = steam.gate(now: fixed).patch().backup, two = steam.gate(now: fixed).unpatch().backup
        #expect(one != nil && two != nil && one != two && steam.backups.count == 3)
    }

    @Test func aLinkUnderOneOfTheTwoNamesIsNotFollowed() throws {
        let scratch = Scratch("row")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let outside = scratch.url.appendingPathComponent("outside.sh")
        write("untouched", to: outside)
        try FileManager.default.createSymbolicLink(atPath: steam.launcherURL.path, withDestinationPath: outside.path)
        let report = steam.gate().patch()
        #expect(report.result == .failed && readText(outside) == "untouched")
        // The application cache as a link to a file elsewhere: not read, not written.
        let real = scratch.url.appendingPathComponent("elsewhere.vdf")
        try FileManager.default.moveItem(at: steam.appInfoURL, to: real)
        try FileManager.default.createSymbolicLink(atPath: steam.appInfoURL.path, withDestinationPath: real.path)
        let bytes = try Data(contentsOf: real)
        try FileManager.default.removeItem(at: steam.launcherURL)
        #expect(steam.gate().patch().result == .failed && steam.gate().status().result == .failed)
        #expect(try Data(contentsOf: real) == bytes)
    }

    @Test func noOtherSourceFileSpellsTheTwoPaths() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        var checked = 0
        for target in try FileManager.default.contentsOfDirectory(atPath: sources.path).sorted() {
            let folder = sources.appendingPathComponent(target)
            guard FileTree.entryKind(atPath: folder.path) == .directory else { continue }
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") && name != "SteamRowGate.swift" {
                let text = try #require(readText(folder.appendingPathComponent(name)))
                checked += 1
                // (WindowsLayout.swift names the bare folder "appcache" among the folders of a copied
                // Windows installation that are never entered; that is no path of this Mac's Steam.)
                for needle in ["appinfo.vdf", "appinfo.", "appcache/", "launch-driftglass", "common/wallpaper_engine/launch", SteamRowGate.launcherName] {
                    #expect(!text.contains(needle), "\(target)/\(name) contains \(needle)")
                }
                // And nobody else asks the gate's type for the two paths.
                #expect(!text.contains("appInfoRelativePath") && !text.contains("launcherRelativePath"), "\(target)/\(name)")
            }
        }
        #expect(checked >= 30)
        #expect(SteamRowGate.appInfoRelativePath == "appcache/appinfo.vdf")
        #expect(SteamRowGate.launcherRelativePath == "steamapps/common/wallpaper_engine/launch-driftglass.sh")
    }

    @Test func theProcessTableIsReadWithoutAskingAnybody() {
        let names = ProcessList.names()
        #expect(names.count > 5)
        // This very process is in it (the name is cut by the kernel, so compare the beginning).
        let own = ProcessInfo.processInfo.processName
        #expect(names.contains { !$0.isEmpty && (own.hasPrefix($0) || $0.hasPrefix(own)) }, "\(own) not among \(names.count) names")
        #expect(!ProcessList.isRunning(named: "no-such-process-\(UUID().uuidString.prefix(6))"))
        #expect(ProcessList.steamClientName == "steam_osx")
    }
}

@Suite struct SteamRowCommandTests {
    func environment(_ steam: FakeRowSteam, running: Bool = false, variables: [String: String] = [:], executable: String = "/tmp/build/driftglass-steamrow") -> SteamRowCommand.Environment {
        var environment = SteamRowCommand.Environment(variables: variables, executablePath: executable)
        environment.realSteamRoot = steam.scratch.sub("not-the-real-root")
        environment.defaultSupportDirectory = steam.scratch.sub("default-support")
        environment.steamIsRunning = { running }
        environment.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        return environment
    }

    func object(_ output: String) throws -> [String: Any] {
        #expect(output.hasSuffix("\n") && output.split(separator: "\n").count == 1)
        return try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
    }

    @Test func statusPatchAndUnpatchPrintOneObjectWithTheEightNames() throws {
        let scratch = Scratch("rowcli")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        let common = ["--steam-root", steam.root.path, "--support-dir", steam.support.path, "--json"]
        let names: Set<String> = ["installed", "patched", "steamRunning", "changeNumber", "launcher", "result", "detail", "backup"]

        let status = SteamRowCommand.run(["status"] + common, environment: environment(steam))
        var json = try object(status.output)
        #expect(status.exitCode == 0 && Set(json.keys) == names)
        #expect(json["installed"] as? Bool == true && json["patched"] as? Bool == false && json["steamRunning"] as? Bool == false)
        #expect(json["changeNumber"] as? Int == 40_000_001 && json["launcher"] as? String == "missing" && json["result"] as? String == "ok")
        #expect(json["detail"] is NSNull && json["backup"] is NSNull)

        let patch = SteamRowCommand.run(["patch", "--if-needed"] + common, environment: environment(steam))
        json = try object(patch.output)
        #expect(patch.exitCode == 0 && Set(json.keys) == names && json["result"] as? String == "patched" && json["patched"] as? Bool == true)
        #expect(json["launcher"] as? String == "written" && (json["backup"] as? String)?.hasPrefix(steam.support.path + "/steam-backup/appinfo-") == true)
        // Not inside a bundle: the launcher starts the installed application.
        #expect(readText(steam.launcherURL)?.contains("APP='/Applications/Driftglass.app'") == true)

        let again = SteamRowCommand.run(["patch", "--if-needed"] + common, environment: environment(steam, running: true))
        #expect(try again.exitCode == 0 && (object(again.output))["result"] as? String == "already")

        let busy = SteamRowCommand.run(["unpatch"] + common, environment: environment(steam, running: true))
        json = try object(busy.output)
        #expect(busy.exitCode == 3 && json["result"] as? String == "steam-running" && json["steamRunning"] as? Bool == true && json["patched"] as? Bool == true)

        let undone = SteamRowCommand.run(["unpatch"] + common, environment: environment(steam))
        json = try object(undone.output)
        #expect(undone.exitCode == 0 && json["result"] as? String == "unpatched" && json["launcher"] as? String == "missing" && json["patched"] as? Bool == false)
    }

    @Test func theExitCodesFollowTheResult() throws {
        let scratch = Scratch("rowcli")
        defer { scratch.remove() }
        let notInstalled = FakeRowSteam(scratch, installed: false)
        let common = ["--steam-root", notInstalled.root.path, "--support-dir", notInstalled.support.path]
        var run = SteamRowCommand.run(["patch"] + common, environment: environment(notInstalled))
        #expect(try run.exitCode == 4 && (object(run.output))["result"] as? String == "not-installed")
        // A status of a row that is not installed is still a status.
        run = SteamRowCommand.run(["status"] + common, environment: environment(notInstalled))
        #expect(try run.exitCode == 0 && (object(run.output))["installed"] as? Bool == false)

        var bytes = SyntheticAppInfo().standardFile()
        bytes[3] = 0x08
        write(Data(bytes), to: notInstalled.appInfoURL)
        run = SteamRowCommand.run(["status"] + common, environment: environment(notInstalled))
        #expect(try run.exitCode == 5 && (object(run.output))["result"] as? String == "format-changed" && (object(run.output))["changeNumber"] is NSNull)

        for wrong in [[], ["patch", "unpatch"], ["repair"], ["patch", "--steam-root"], ["status", "--verbose"]] {
            run = SteamRowCommand.run(wrong, environment: environment(notInstalled))
            let json = try object(run.output)
            #expect(run.exitCode == 1 && json["result"] as? String == "failed" && (json["detail"] as? String)?.contains("usage") == true, "\(wrong)")
        }
    }

    @Test func theEnvironmentNamesTheRootTheSupportFolderAndTheBundle() throws {
        let scratch = Scratch("rowcli")
        defer { scratch.remove() }
        let steam = FakeRowSteam(scratch)
        // A helper inside a bundle starts that bundle; an agent's run-time directory keeps the backups.
        let helper = scratch.url.appendingPathComponent("My Build's.app/Contents/Helpers/driftglass-steamrow").path
        let variables = ["DRIFTGLASS_STEAM_ROOT": steam.root.path, "DRIFTGLASS_RUNTIME_DIR": steam.support.path]
        var custom = environment(steam, variables: variables, executable: helper)
        let run = SteamRowCommand.run(["patch", "--if-needed", "--json"], environment: custom)
        #expect(try run.exitCode == 0 && (object(run.output))["result"] as? String == "patched")
        let text = try #require(readText(steam.launcherURL))
        #expect(text.contains("APP='" + scratch.url.path + "/My Build'\\''s.app'"))
        #expect(steam.backups.count == 1)

        // Without a support folder a root that is not the real one is refused before anything is written.
        _ = SteamRowCommand.run(["unpatch", "--json"], environment: custom)
        var bare = environment(steam, variables: ["DRIFTGLASS_STEAM_ROOT": steam.root.path])
        bare.defaultSupportDirectory = LibraryPaths.applicationSupport
        let before = steam.everything()
        let refused = SteamRowCommand.run(["patch"], environment: bare)
        #expect(try refused.exitCode == 1 && (object(refused.output))["detail"] as? String != nil && steam.everything() == before)

        // The stand-in for the process table counts only for a root that is not the real one.
        custom.steamIsRunning = nil
        custom.variables["DRIFTGLASS_STEAMROW_TEST_RUNNING"] = "1"
        let busy = SteamRowCommand.run(["patch"], environment: custom)
        #expect(try busy.exitCode == 3 && (object(busy.output))["steamRunning"] as? Bool == true)
        custom.variables["DRIFTGLASS_STEAMROW_TEST_RUNNING"] = "0"
        #expect(SteamRowCommand.run(["patch"], environment: custom).exitCode == 0)
    }
}

@Suite struct SteamRowLauncherTests {
    /// Runs the launcher text with stand-ins for `open` and for the window app: no application is
    /// started and nothing appears on the screen.
    struct Stage {
        let scratch = Scratch("launch")
        let bundle: URL
        let opener: URL
        let script: URL

        init() {
            bundle = scratch.url.appendingPathComponent("Stand In.app")
            opener = scratch.url.appendingPathComponent("fake-open")
            script = scratch.url.appendingPathComponent("launcher.sh")
            let folder = scratch.url.path
            // The stand-in for `open -W`: notes its arguments and stays until it is told to end, or
            // until its folder is gone or a minute has passed (a test run that dies leaves nothing behind).
            write("#!/bin/sh\necho $$ > '\(folder)/open-pid'\nprintf '%s\\n' \"$@\" > '\(folder)/open-arguments'\nn=0\nwhile [ ! -f '\(folder)/window-closed' ] && [ -d '\(folder)' ] && [ \"$n\" -lt 1200 ]; do sleep 0.05; n=$((n + 1)); done\nexit 0\n", to: opener)
            // The stand-in for the window app: notes that it was asked to close its window.
            let app = bundle.appendingPathComponent("Contents/MacOS/Driftglass")
            write("#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(folder)/app-arguments'\n[ -f '\(folder)/ignore-quit' ] || touch '\(folder)/window-closed'\nexit 0\n", to: app)
            write(SteamRowGate.launcherText(bundle: bundle.path, openTool: opener.path), to: script)
            for url in [opener, app, script] { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        }

        func start() throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [script.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }

        func waitFor(_ name: String, seconds: Double = 10) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if exists(scratch.url.appendingPathComponent(name)) { return true }
                usleep(20_000)
            }
            return false
        }

        func waitForExit(_ process: Process, seconds: Double) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while process.isRunning, Date() < deadline { usleep(20_000) }
            return !process.isRunning
        }
    }

    @Test func itStartsTheBundleAndEndsWhenTheWindowAppEnds() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        let process = try stage.start()
        #expect(stage.waitFor("open-arguments"))
        #expect(readText(stage.scratch.url.appendingPathComponent("open-arguments")) == "-W\n-a\n\(stage.bundle.path)\n--args\n--show\ninstalled\n")
        #expect(process.isRunning)
        // The window app ends by itself: the launcher ends with it and never asked for a close.
        write("", to: stage.scratch.url.appendingPathComponent("window-closed"))
        #expect(stage.waitForExit(process, seconds: 10) && process.terminationStatus == 0)
        #expect(!exists(stage.scratch.url.appendingPathComponent("app-arguments")))
    }

    @Test func onTermItAsksTheWindowAppToCloseAndExitsZero() throws {
        for signal in [SIGTERM, SIGINT] {
            let stage = Stage()
            defer { stage.scratch.remove() }
            let process = try stage.start()
            #expect(stage.waitFor("open-arguments"))
            kill(process.processIdentifier, signal)
            #expect(stage.waitForExit(process, seconds: 8), "signal \(signal)")
            #expect(process.terminationReason == .exit && process.terminationStatus == 0)
            #expect(readText(stage.scratch.url.appendingPathComponent("app-arguments")) == "--quit-window\n")
        }
    }

    @Test func aWindowAppThatDoesNotCloseHoldsItForTenSecondsAtMost() throws {
        let stage = Stage()
        defer { stage.scratch.remove() }
        write("", to: stage.scratch.url.appendingPathComponent("ignore-quit"))
        let process = try stage.start()
        #expect(stage.waitFor("open-arguments"))
        let started = Date()
        kill(process.processIdentifier, SIGTERM)
        #expect(stage.waitForExit(process, seconds: 20) && process.terminationStatus == 0)
        let took = Date().timeIntervalSince(started)
        // A deadline by the clock: between 9 and 10 s of waiting, plus what the processes cost.
        #expect(took >= 8.9 && took < 13, "took \(took) s")
        // The launcher ended the stand-in for `open` before it left: nothing of it stays behind.
        let pid = pid_t(readText(stage.scratch.url.appendingPathComponent("open-pid"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        #expect(pid > 1)
        var gone = false
        for _ in 0..<100 where !gone {
            gone = kill(pid, 0) != 0
            if !gone { usleep(20_000) }
        }
        #expect(gone, "the stand-in for open (pid \(pid)) is still running")
        write("", to: stage.scratch.url.appendingPathComponent("window-closed"))
    }
}
