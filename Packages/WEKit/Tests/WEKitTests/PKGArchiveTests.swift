import Foundation
import Testing
@testable import WEKit

@Suite struct PKGArchiveTests {
    static let files: [(String, Data)] = [
        ("scene.json", Data(#"{"objects": []}"#.utf8)),
        ("materials/background.tex", Data((0..<200).map { UInt8($0) })),
        ("materials/background.json", Data(#"{"passes": []}"#.utf8)),
        ("shaders/effects/Blur.frag", Data("void main() {}".utf8)),
        ("empty.bin", Data()),
        ("models/фон.json", Data("{}".utf8)),
    ]

    @Test func listsAndReadsEntries() throws {
        let archive = try PKGArchive(data: PKGFixture(version: "PKGV0019", files: Self.files).build())
        #expect(archive.version == "PKGV0019")
        #expect(archive.versionNumber == 19)
        #expect(archive.entries.map(\.name) == Self.files.map(\.0))
        #expect(archive.entries.allSatisfy { $0.isInsideFile })
        for (name, bytes) in Self.files {
            #expect(try Data(archive.data(named: name)) == bytes)
        }
        // Offsets count from the end of the entry table.
        #expect(archive.entries[1].offset == Self.files[0].1.count)
        #expect(archive.payloadSize == Self.files.reduce(0) { $0 + $1.1.count })
        #expect(archive.fileSize == archive.dataStart + archive.payloadSize)
    }

    @Test func findsEntriesWithoutRegardToCaseAndSeparators() throws {
        let archive = try PKGArchive(data: PKGFixture(files: Self.files).build())
        #expect(archive.entry(named: "shaders/effects/blur.frag")?.name == "shaders/effects/Blur.frag")
        #expect(archive.entry(named: "shaders\\effects\\Blur.frag") != nil)
        #expect(archive.entry(named: "/scene.json") != nil)
        #expect(archive.contains("MATERIALS/BACKGROUND.TEX"))
        #expect(!archive.contains("absent.json"))
        #expect(errorKind { _ = try archive.data(named: "absent.json") } == "notFound")
    }

    @Test func opensAFileThroughAMapping() throws {
        let dir = try TempDir()
        let url = try dir.write("scene.pkg", PKGFixture(version: "PKGV0002", files: Self.files).build())
        let archive = try PKGArchive(url: url)
        #expect(archive.version == "PKGV0002")
        #expect(try Data(archive.data(named: "materials/background.tex")) == Self.files[1].1)
        #expect(errorKind { _ = try PKGArchive(url: dir.file("absent.pkg")) } == "io")
        #expect(errorKind { _ = try PKGArchive(url: dir.url) } == "io")
    }

    @Test func emptyAndSpecialFilesAreTypedErrors() throws {
        let dir = try TempDir()
        let empty = try dir.write("empty.pkg", Data())
        #expect(errorKind { _ = try PKGArchive(url: empty) } == "truncated")
        #expect(errorKind { _ = try TEXImage(url: empty) } == "truncated")
        // A device is not read at all.
        #expect(errorKind { _ = try PKGArchive(url: URL(fileURLWithPath: "/dev/zero")) } == "io")
        #expect(errorKind { _ = try TEXImage(url: URL(fileURLWithPath: "/dev/null")) } == "io")
    }

    @Test(arguments: ["PKGV0001", "PKGV0013", "PKGV0023", "PKGV0099"])
    func everyVersionReadsTheSame(version: String) throws {
        let archive = try PKGArchive(data: PKGFixture(version: version, files: Self.files).build())
        #expect(archive.version == version)
        #expect(archive.entries.count == Self.files.count)
    }

    @Test func extractsToADirectory() throws {
        let dir = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: Self.files).build())
        let out = dir.file("out")
        let report = try archive.extract(to: out)
        #expect(report.filesWritten == Self.files.count)
        #expect(report.bytesWritten == Int64(Self.files.reduce(0) { $0 + $1.1.count }))
        #expect(report.skipped.isEmpty)
        for (name, bytes) in Self.files {
            #expect(try Data(contentsOf: out.appendingPathComponent(name)) == bytes)
        }
    }

    @Test func existingFilesAreNotReplacedUnlessAsked() throws {
        let dir = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: [("a/b.txt", Data("new".utf8))]).build())
        try dir.write("out/a/b.txt", "old")
        #expect(errorKind { try archive.extract(to: dir.file("out")) } == "io")
        #expect(try String(contentsOf: dir.file("out/a/b.txt"), encoding: .utf8) == "old")

        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        try archive.extract(to: dir.file("out"), options: options)
        #expect(try String(contentsOf: dir.file("out/a/b.txt"), encoding: .utf8) == "new")
    }

    // MARK: Hostile names

    static let hostileNames = [
        "../evil.txt", "/abs/evil.txt", "a/../../evil.txt", "..", "a/..", "./../evil.txt", "a\\..\\..\\evil.txt",
        "\\evil.txt", "C:\\Windows\\evil.txt", "c:/evil.txt", "", "/", "a/\u{0}b.txt", "a\nb.txt", "~/evil.txt",
        "~", "a/~", ".", "./", "./.",
        "a/b:stream.txt", String(repeating: "x", count: 300) + ".txt",
        Array(repeating: "d", count: 70).joined(separator: "/"),
    ]

    @Test(arguments: hostileNames)
    func hostileEntryNamesAreRefusedBeforeAnythingIsWritten(name: String) throws {
        let parent = try TempDir()
        let good = Data("good".utf8)
        let archive = try PKGArchive(data: PKGFixture(files: [("first.txt", good), (name, Data("evil".utf8)), ("last.txt", good)]).build())
        // Listing works and shows the name as it is stored.
        #expect(archive.entries[1].name == name)
        let out = parent.file("out")
        #expect(errorKind { try archive.extract(to: out) } == "unsafePath")
        // The good entries were not written either, and nothing appeared beside the destination.
        #expect(parent.listing().isEmpty)
    }

    @Test func hostileEntriesCanBeSkipped() throws {
        let parent = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: [
            ("first.txt", Data("1".utf8)), ("../evil.txt", Data("evil".utf8)), ("/abs.txt", Data("evil".utf8)), ("sub/last.txt", Data("2".utf8)),
        ]).build())
        var options = PKGArchive.ExtractOptions()
        options.skipInvalidEntries = true
        let report = try archive.extract(to: parent.file("out"), options: options)
        #expect(report.filesWritten == 2)
        #expect(report.skipped.map(\.name) == ["../evil.txt", "/abs.txt"])
        #expect(parent.listing() == ["out/first.txt", "out/sub/last.txt"])
    }

    @Test func aSymbolicLinkInTheDestinationCannotRedirectADirectory() throws {
        let parent = try TempDir()
        try FileManager.default.createDirectory(at: parent.file("outside"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: parent.file("out"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent.file("out/materials"), withDestinationURL: parent.file("outside"))
        let archive = try PKGArchive(data: PKGFixture(files: [("materials/a.tex", Data("payload".utf8))]).build())
        #expect(errorKind { try archive.extract(to: parent.file("out")) } == "unsafePath")
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.file("outside").path).isEmpty)

        // Overwriting does not help the attacker either: a directory link is never followed.
        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        #expect(errorKind { try archive.extract(to: parent.file("out"), options: options) } == "unsafePath")
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.file("outside").path).isEmpty)
    }

    @Test func aSymbolicLinkInTheDestinationCannotRedirectAFile() throws {
        let parent = try TempDir()
        let victim = try parent.write("victim.txt", "untouched")
        try FileManager.default.createDirectory(at: parent.file("out"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent.file("out/a.txt"), withDestinationURL: victim)
        let archive = try PKGArchive(data: PKGFixture(files: [("a.txt", Data("payload".utf8))]).build())

        #expect(errorKind { try archive.extract(to: parent.file("out")) } == "io")
        #expect(try String(contentsOf: victim, encoding: .utf8) == "untouched")

        // With overwriting the link itself is replaced by a regular file; its target stays as it was.
        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        try archive.extract(to: parent.file("out"), options: options)
        #expect(try String(contentsOf: victim, encoding: .utf8) == "untouched")
        let attributes = try FileManager.default.attributesOfItem(atPath: parent.file("out/a.txt").path)
        #expect(attributes[.type] as? FileAttributeType == .typeRegular)
        #expect(try String(contentsOf: parent.file("out/a.txt"), encoding: .utf8) == "payload")
    }

    @Test func aHardLinkInTheDestinationIsReplacedNotWrittenThrough() throws {
        let parent = try TempDir()
        let victim = try parent.write("victim.txt", "untouched")
        try FileManager.default.createDirectory(at: parent.file("out"), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: victim, to: parent.file("out/a.txt"))
        let archive = try PKGArchive(data: PKGFixture(files: [("a.txt", Data("payload".utf8))]).build())
        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        try archive.extract(to: parent.file("out"), options: options)
        #expect(try String(contentsOf: victim, encoding: .utf8) == "untouched")
        #expect(try String(contentsOf: parent.file("out/a.txt"), encoding: .utf8) == "payload")
    }

    static let collidingNames = [
        ["Readme.txt", "README.TXT"], ["a/b.txt", "a\\b.txt"], ["caf\u{E9}.txt", "cafe\u{301}.txt"], ["a", "a/b.txt"], ["a/b/c.txt", "a/b"],
        // Pairs that a single mapping to lower case does not bring together, but the volume does.
        ["stra\u{DF}e.txt", "STRASSE.txt"], ["\u{17F}.txt", "s.txt"], ["\u{3C2}.txt", "\u{3C3}.txt"], ["\u{FB01}.txt", "fi.txt"],
        ["\u{1E9E}.txt", "ss.txt"], ["\u{212A}.txt", "k.txt"], ["\u{130}.txt", "i\u{307}.txt"],
        ["stra\u{DF}e/a.txt", "STRASSE"], ["a.txt", "./a.txt"], ["a/b.txt", "a/./b.txt"],
    ]

    @Test(arguments: collidingNames)
    func collidingNamesAreRefused(names: [String]) throws {
        let parent = try TempDir()
        let good = Data("good".utf8)
        let files = [("first.txt", good)] + names.map { ($0, Data("x".utf8)) } + [("last.txt", good)]
        let archive = try PKGArchive(data: PKGFixture(files: files).build())
        #expect(errorKind { try archive.extract(to: parent.file("out")) } == "invalid")
        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        #expect(errorKind { try archive.extract(to: parent.file("out"), options: options) } == "invalid")
        // Refused before anything was created, the destination folder included.
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.url.path).isEmpty)

        // Skipping keeps the first of the two and says which one was left out.
        options.overwrite = false
        options.skipInvalidEntries = true
        let report = try archive.extract(to: parent.file("out"), options: options)
        #expect(report.filesWritten == 3)
        #expect(report.skipped.count == 1)
        #expect(parent.listing().count == 3)
    }

    // MARK: The volume has the last word

    /// Whether the volume of the test folder takes "a" and "A" for one name (the default APFS does).
    static func volumeIgnoresCase(_ dir: TempDir) throws -> Bool {
        try dir.write("case-probe", "x")
        defer { try? FileManager.default.removeItem(at: dir.file("case-probe")) }
        return FileManager.default.fileExists(atPath: dir.file("CASE-PROBE").path)
    }

    /// The names as they are, so that nothing is caught before writing.
    static func exactKey(_ components: [String]) -> String { components.joined(separator: "/") }

    static let foldedPair: [(String, Data)] = [
        ("first.txt", Data("1".utf8)), ("stra\u{DF}e.txt", Data("2".utf8)), ("STRASSE.txt", Data("3".utf8)), ("last.txt", Data("4".utf8)),
    ]

    @Test func aCollisionTheKeyMissesIsCaughtByTheVolumeBeforeTheDestinationChanges() throws {
        let parent = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: Self.foldedPair).build())
        let out = parent.file("out")
        guard try Self.volumeIgnoresCase(parent) else {
            // On a volume that tells the two names apart there is no collision to catch.
            #expect(try archive.extract(to: out, options: .init(), collisionKey: Self.exactKey).filesWritten == 4)
            return
        }

        // Without overwriting: an error that names the cause, and nothing left behind.
        do {
            _ = try archive.extract(to: out, options: .init(), collisionKey: Self.exactKey)
            Issue.record("the collision was not noticed")
        } catch let error as WEKitError {
            #expect(error.kind == "invalid")
            #expect(error.description.contains("STRASSE.txt"))
            #expect(error.description.contains("same name as another entry"))
            #expect(!error.description.contains("overwriting is off"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.url.path).isEmpty)

        // With overwriting: before this was fixed the run reported four files, wrote three and had
        // deleted one of its own. Now it fails, and what was in the destination is still there.
        try parent.write("out/first.txt", "old")
        try parent.write("out/keep.txt", "keep")
        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        #expect(errorKind { _ = try archive.extract(to: out, options: options, collisionKey: Self.exactKey) } == "invalid")
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["first.txt", "keep.txt"])
        #expect(try String(contentsOf: parent.file("out/first.txt"), encoding: .utf8) == "old")

        // Skipping: the count is the number of files that exist afterwards.
        options.skipInvalidEntries = true
        let report = try archive.extract(to: out, options: options, collisionKey: Self.exactKey)
        #expect(report.filesWritten == 3)
        #expect(report.bytesWritten == 3)
        #expect(report.skipped.map(\.name) == ["STRASSE.txt"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == ["first.txt", "keep.txt", "last.txt", "stra\u{DF}e.txt"])
        #expect(try String(contentsOf: parent.file("out/first.txt"), encoding: .utf8) == "1")
        #expect(try String(contentsOf: parent.file("out/stra\u{DF}e.txt"), encoding: .utf8) == "2")
    }

    @Test func aFileAndADirectoryTheVolumeTakesForOneNameAreCaught() throws {
        let parent = try TempDir()
        guard try Self.volumeIgnoresCase(parent) else { return }
        for names in [["stra\u{DF}e", "STRASSE/b.txt"], ["STRASSE/b.txt", "stra\u{DF}e"]] {
            let archive = try PKGArchive(data: PKGFixture(files: names.map { ($0, Data("x".utf8)) }).build())
            #expect(errorKind { _ = try archive.extract(to: parent.file("out"), options: .init(), collisionKey: Self.exactKey) } == "invalid", "\(names)")
            #expect(try FileManager.default.contentsOfDirectory(atPath: parent.url.path).isEmpty)
        }
        // Two directories the volume takes for one are one directory, as on the system the files come from.
        let merged = try PKGArchive(data: PKGFixture(files: [("Dir/a.txt", Data("a".utf8)), ("dir/b.txt", Data("b".utf8))]).build())
        #expect(try merged.extract(to: parent.file("out")).filesWritten == 2)
        #expect(parent.listing().count == 2)
    }

    @Test func nothingIsMovedWhenTheDestinationAlreadyHoldsOneOfTheNames() throws {
        let parent = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: [("a.txt", Data("A".utf8)), ("sub/b.txt", Data("B".utf8)), ("c.txt", Data("C".utf8))]).build())
        try parent.write("out/sub/b.txt", "old")
        do {
            try archive.extract(to: parent.file("out"))
            Issue.record("an existing file was replaced without being asked")
        } catch let error as WEKitError {
            #expect(error.kind == "io")
            #expect(error.description.contains("already exists"))
        }
        // a.txt comes before the existing file in the table and still was not written.
        #expect(parent.listing() == ["out/sub/b.txt"])
        #expect(try String(contentsOf: parent.file("out/sub/b.txt"), encoding: .utf8) == "old")

        // A directory where a file has to go cannot be replaced, with or without overwriting.
        try FileManager.default.createDirectory(at: parent.file("out/c.txt"), withIntermediateDirectories: true)
        var options = PKGArchive.ExtractOptions()
        options.overwrite = true
        #expect(errorKind { try archive.extract(to: parent.file("out"), options: options) } == "io")
        #expect(parent.listing() == ["out/sub/b.txt"])
        #expect(try String(contentsOf: parent.file("out/sub/b.txt"), encoding: .utf8) == "old")
    }

    @Test func noStagingFolderIsLeftBehind() throws {
        let parent = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: Self.files).build())
        try archive.extract(to: parent.file("out"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.file("out").path).sorted() == ["empty.bin", "materials", "models", "scene.json", "shaders"])
        // Nor after a run that fails while looking at the destination.
        #expect(errorKind { try archive.extract(to: parent.file("out")) } == "io")
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.file("out").path).count == 5)
        // An empty package leaves an empty folder.
        try PKGArchive(data: PKGFixture(files: []).build()).extract(to: parent.file("empty"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.file("empty").path).isEmpty)
    }

    @Test func namesWithADotComponentOrATildeAreOrdinaryNames() throws {
        let parent = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: [
            ("~backup.png", Data("1".utf8)), ("./a/./b.txt", Data("2".utf8)), ("~tmp/c.txt", Data("3".utf8)), (".\\d.txt", Data("4".utf8)),
        ]).build())
        #expect(try archive.extract(to: parent.file("out")).filesWritten == 4)
        #expect(parent.listing() == ["out/a/b.txt", "out/d.txt", "out/~backup.png", "out/~tmp/c.txt"])
        // Lookups read the names the same way.
        #expect(archive.entry(named: "a/b.txt")?.name == "./a/./b.txt")
        #expect(archive.entry(named: "./A/B.txt")?.name == "./a/./b.txt")
        #expect(archive.entry(named: "d.txt") != nil)
        #expect(try Data(archive.data(named: "./~backup.png")) == Data("1".utf8))
    }

    // MARK: Hostile tables

    @Test func entriesOutsideTheFileAreListedButNeverRead() throws {
        var fixture = PKGFixture(files: [("good.txt", Data("good".utf8))])
        fixture.table.append(.init(name: Array("beyond.bin".utf8), offset: 1000, length: 10))
        fixture.table.append(.init(name: Array("long.bin".utf8), offset: 2, length: 0xFFFF_FFFF))
        fixture.table.append(.init(name: Array("far.bin".utf8), offset: 0xFFFF_FFFF, length: 0xFFFF_FFFF))
        fixture.table.append(.init(name: Array("edge.bin".utf8), offset: 4, length: 0))
        let archive = try PKGArchive(data: fixture.build())
        #expect(archive.entries.map(\.isInsideFile) == [true, false, false, false, true])
        #expect(try Data(archive.data(named: "good.txt")) == Data("good".utf8))
        #expect(try archive.data(named: "edge.bin").isEmpty)
        for name in ["beyond.bin", "long.bin", "far.bin"] {
            #expect(errorKind { _ = try archive.data(named: name) } == "invalid")
        }

        let parent = try TempDir()
        #expect(errorKind { try archive.extract(to: parent.file("out")) } == "invalid")
        #expect(parent.listing().isEmpty)

        var options = PKGArchive.ExtractOptions()
        options.skipInvalidEntries = true
        let report = try archive.extract(to: parent.file("out"), options: options)
        #expect(report.filesWritten == 2)
        #expect(report.skipped.count == 3)
        #expect(parent.listing() == ["out/edge.bin", "out/good.txt"])
    }

    @Test func overlappingEntriesCannotMultiplyThePayload() throws {
        var fixture = PKGFixture()
        fixture.payload = Data(repeating: 0x41, count: 1000)
        for index in 0..<50 {
            fixture.table.append(.init(name: Array("copy\(index).bin".utf8), offset: 0, length: 1000))
        }
        let archive = try PKGArchive(data: fixture.build())
        let parent = try TempDir()
        #expect(errorKind { try archive.extract(to: parent.file("out")) } == "invalid")
        #expect(parent.listing().isEmpty)

        var options = PKGArchive.ExtractOptions()
        options.allowOverlappingEntries = true
        #expect(try archive.extract(to: parent.file("out"), options: options).filesWritten == 50)
    }

    @Test func extractionChecksFreeSpace() throws {
        let parent = try TempDir()
        let archive = try PKGArchive(data: PKGFixture(files: [("a.txt", Data("x".utf8))]).build())
        var options = PKGArchive.ExtractOptions()
        options.freeSpaceReserve = Int64.max / 2
        #expect(errorKind { try archive.extract(to: parent.file("out"), options: options) } == "io")
        #expect(parent.listing().isEmpty)
    }

    @Test func malformedHeadersAreTypedErrors() {
        func kind(_ build: (inout ByteWriter) -> Void) -> String {
            var writer = ByteWriter()
            build(&writer)
            let data = writer.data
            return errorKind { _ = try PKGArchive(data: data) }
        }
        #expect(kind { _ in } == "truncated")
        #expect(kind { $0.bytes([1, 2, 3]) } == "truncated")
        #expect(kind { $0.lengthPrefixed("ZIPV0001"); $0.i32(0) } == "badMagic")
        #expect(kind { $0.i32(0); $0.i32(0) } == "badMagic")
        #expect(kind { $0.i32(-1) } == "badMagic")
        #expect(kind { $0.i32(1_000_000) } == "badMagic")
        #expect(kind { $0.bytes(Array("PK\u{3}\u{4}zipzipzip".utf8)) } == "badMagic")
        #expect(kind { $0.lengthPrefixed("PKGV0019") } == "truncated")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(-1) } == "invalid")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(2_000_000_000) } == "limitExceeded")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(500_000) } == "truncated")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(1); $0.i32(-5); $0.u32(0); $0.u32(0) } == "invalid")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(1); $0.i32(1_000_000); $0.u32(0); $0.u32(0) } == "limitExceeded")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(1); $0.i32(100); $0.u32(0); $0.u32(0) } == "truncated")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(1); $0.lengthPrefixed("a.txt"); $0.u32(0) } == "truncated")
        #expect(kind { $0.lengthPrefixed("PKGV0019"); $0.i32(0) } == "none")
    }

    @Test func everyTruncationIsATypedErrorOrAShorterListing() throws {
        let full = PKGFixture(files: Self.files).build()
        let tableEnd = try PKGArchive(data: full).dataStart
        for length in 0..<full.count {
            let cut = full.prefix(length)
            do {
                let archive = try PKGArchive(data: Data(cut))
                // The table is complete; entries beyond the cut must be marked and unreadable.
                #expect(length >= tableEnd)
                for entry in archive.entries {
                    if entry.isInsideFile {
                        #expect(try archive.data(for: entry).count == entry.length)
                    } else {
                        #expect(errorKind { _ = try archive.data(for: entry) } == "invalid")
                    }
                }
            } catch let error as WEKitError {
                #expect(length < tableEnd, "unexpected \(error) at \(length)")
            }
        }
    }

    @Test func aSliceOfALargerBufferReadsCorrectly() throws {
        // A package embedded in other data: indices of the slice do not start at zero.
        var outer = Data(repeating: 0xEE, count: 37)
        let package = PKGFixture(files: Self.files).build()
        outer.append(package)
        outer.append(Data(repeating: 0xEE, count: 5))
        let slice = outer[37..<(37 + package.count)]
        let archive = try PKGArchive(data: slice)
        for (name, bytes) in Self.files {
            #expect(try Data(archive.data(named: name)) == bytes)
        }
    }

    @Test func randomDamageNeverCrashes() throws {
        let original = PKGFixture(files: Self.files).build()
        var generator = SeededGenerator(seed: 20261118)
        var parsed = 0
        for _ in 0..<3000 {
            var bytes = [UInt8](original)
            for _ in 0..<Int.random(in: 1...6, using: &generator) {
                let index = Int.random(in: 0..<min(bytes.count, 160), using: &generator)
                bytes[index] = UInt8.random(in: 0...255, using: &generator)
            }
            guard let archive = try? PKGArchive(data: Data(bytes)) else { continue }
            parsed += 1
            for entry in archive.entries {
                if let data = try? archive.data(for: entry) { #expect(data.count == entry.length) }
                _ = try? SafePath.components(of: entry.name)
            }
        }
        #expect(parsed > 0)
    }
}

@Suite struct SafePathTests {
    @Test func acceptsOrdinaryRelativePaths() throws {
        #expect(try SafePath.components(of: "materials/a.tex") == ["materials", "a.tex"])
        #expect(try SafePath.components(of: "materials\\sub\\a.tex") == ["materials", "sub", "a.tex"])
        #expect(try SafePath.components(of: "a//b/") == ["a", "b"])
        #expect(try SafePath.components(of: "..hidden/...dots") == ["..hidden", "...dots"])
        #expect(try SafePath.components(of: "名前/ファイル.json") == ["名前", "ファイル.json"])
    }

    @Test func dotComponentsAreDroppedAndATildeInANameIsOrdinary() throws {
        #expect(try SafePath.components(of: "./clip.mp4") == ["clip.mp4"])
        #expect(try SafePath.components(of: ".\\a\\.\\b.txt") == ["a", "b.txt"])
        #expect(try SafePath.components(of: "a/./b/.") == ["a", "b"])
        #expect(try SafePath.components(of: "~clip.mp4") == ["~clip.mp4"])
        #expect(try SafePath.components(of: "~tmp/a~/b~.png") == ["~tmp", "a~", "b~.png"])
        // A name that is only "~" stays refused: a shell would read it as the home directory.
        #expect(errorKind { _ = try SafePath.components(of: "a/~/b") } == "unsafePath")
    }

    @Test func theCollisionKeyFoldsCaseFully() {
        func same(_ a: String, _ b: String) -> Bool { SafePath.collisionKey([a]) == SafePath.collisionKey([b]) }
        #expect(same("stra\u{DF}e", "STRASSE"))
        #expect(same("\u{1E9E}", "ss"))
        #expect(same("\u{17F}", "S"))
        #expect(same("\u{3C2}", "\u{3A3}"))
        #expect(same("\u{FB01}", "FI"))
        #expect(same("caf\u{E9}", "CAFE\u{301}"))
        #expect(same("Привет", "ПРИВЕТ"))
        #expect(!same("a", "b"))
        #expect(!same("ss", "s"))
        #expect(SafePath.collisionKey(["A", "B"]) == SafePath.collisionKey(["a", "b"]))
    }

    @Test(arguments: PKGArchiveTests.hostileNames)
    func refusesHostilePaths(name: String) {
        #expect(errorKind { _ = try SafePath.components(of: name) } == "unsafePath")
    }
}
