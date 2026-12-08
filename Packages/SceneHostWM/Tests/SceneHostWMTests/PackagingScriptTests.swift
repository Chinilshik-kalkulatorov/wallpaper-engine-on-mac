import Foundation
import Testing

/// The scripts that make the static libraries this host is compiled against and links
/// (tools/static-libs.sh) and the engine build that records them (engine/build-engine.sh), after
/// the review of increment 8. Each test works on a scratch root: a copy (APFS clones) of the
/// scripts, the four manifests that set the minimum system, vendor/_build/static and the engine's
/// dist/, so the real files are never changed. Skipped when vendor/_build/static or dist/ is not
/// complete on this Mac (tools/static-libs.sh, engine/build-engine.sh make them).
///
/// What they hold:
/// - `static-libs.sh --check` recomputes what it verifies: an archive replaced after the last run
///   (a new libqjs.a without a new provenance line), a stamp that names another release (a run
///   that stopped half way), a changed SPIRV-Cross line, a licence text without its conditions, a
///   pkg-config file that names a library lib/ does not hold, and a missing provenance.tsv or
///   manifest each make it fail; its summary does not say "no newer" when an archive needs a newer
///   system.
/// - A library's stamp follows the stamps of the libraries it is compiled against (glslang after
///   SPIRV-Tools), so a new SPIRV-Tools builds glslang again.
/// - `build-engine.sh --check` says 2 when dist/ was compiled against other static libraries
///   (archive or header) than vendor/_build/static holds, 1 for other patches, 0 when all agree.
/// - `engine/check-include-paths.sh` fails on an include folder of Homebrew in a compile step.
@Suite(.serialized) struct PackagingScriptTests {
    static let root = WMSupport.packageDirectory.deletingLastPathComponent().deletingLastPathComponent()
    static let staticDir = root.appendingPathComponent("vendor/_build/static", isDirectory: true)
    static let dist = root.appendingPathComponent("vendor/_build/WallpaperMachine/dist", isDirectory: true)
    static let staticComplete = FileManager.default.fileExists(atPath: staticDir.appendingPathComponent("manifest.sha256").path)
        && FileManager.default.fileExists(atPath: staticDir.appendingPathComponent("provenance.tsv").path)
    static let distComplete = FileManager.default.fileExists(atPath: dist.appendingPathComponent("BUILD_INFO").path)
    static let notBuilt: Comment = "vendor/_build/static (tools/static-libs.sh) is not complete on this Mac"

    struct Run { var status: Int32; var output: String }

    static func run(_ arguments: [String], environment: [String: String] = [:]) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["DRIFTGLASS_STATIC_MIN_SYSTEM"] = nil
        for (key, value) in environment { env[key] = value }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// A scratch root that holds what the two scripts read: tools/static-libs.sh, the manifests
    /// of the bundle's packages, the engine folder of this package, vendor/_build/static (without
    /// its sources and logs) and dist/, as clones.
    static func makeRoot() throws -> URL {
        let scratch = try WMSupport.makeScratch()
        let files = FileManager.default
        func clone(_ relative: String) throws {
            let from = root.appendingPathComponent(relative)
            guard files.fileExists(atPath: from.path) else { return }
            let to = scratch.appendingPathComponent(relative)
            try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let copy = try run(["-c", "/bin/cp -c -R \"$0\" \"$1\"", from.path, to.path])
            guard copy.status == 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: copy.output]) }
        }
        try clone("tools/static-libs.sh")
        for package in ["DriftglassApp", "WallpaperAgent", "SceneHostMirage", "SceneHostWM"] {
            try clone("Packages/\(package)/Package.swift")
        }
        for part in ["build-engine.sh", "check-include-paths.sh", "PINNED_COMMIT", "patches"] {
            try clone("Packages/SceneHostWM/engine/\(part)")
        }
        for part in ["lib", "include", "licenses", "downloads", "stamps", "build-support", "provenance.tsv",
                     "manifest.sha256", "PROVENANCE.md", "min-system"] {
            try clone("vendor/_build/static/\(part)")
        }
        try clone("vendor/_build/WallpaperMachine/dist")
        return scratch
    }

    static func staticCheck(_ scratch: URL, environment: [String: String] = [:]) throws -> Run {
        try run([scratch.appendingPathComponent("tools/static-libs.sh").path, "--check"], environment: environment)
    }

    static func engineCheck(_ scratch: URL) throws -> Run {
        try run([scratch.appendingPathComponent("Packages/SceneHostWM/engine/build-engine.sh").path, "--check"])
    }

    /// Replaces a file of the scratch root (never the real one: the clone is unlinked first).
    static func replace(_ scratch: URL, _ relative: String, with data: Data) throws {
        let url = scratch.appendingPathComponent(relative)
        try? FileManager.default.removeItem(at: url)
        try data.write(to: url)
    }

    static func read(_ scratch: URL, _ relative: String) throws -> Data {
        try Data(contentsOf: scratch.appendingPathComponent(relative))
    }

    // MARK: tools/static-libs.sh --check

    @Test(.enabled(if: staticComplete, notBuilt)) func theCheckRecomputesArchivesStampsAndSpirvCross() throws {
        let scratch = try Self.makeRoot()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let clean = try Self.staticCheck(scratch)
        #expect(clean.status == 0, "the untouched copy passes: \(clean.output)")
        #expect(clean.output.contains("static libraries: all present and verified"))

        // An archive replaced after the last complete run (here by one without a single JS_
        // symbol): the provenance line and the downloaded archive still agree, the manifest does not.
        let original = try Self.read(scratch, "vendor/_build/static/lib/libqjs.a")
        try Self.replace(scratch, "vendor/_build/static/lib/libqjs.a",
                         with: try Self.read(scratch, "vendor/_build/static/lib/libbrotlicommon.a"))
        let replaced = try Self.staticCheck(scratch)
        #expect(replaced.status == 1)
        #expect(replaced.output.contains("SHA-256 differs from manifest.sha256: lib/libqjs.a"), "\(replaced.output)")
        #expect(!replaced.output.contains("all present and verified"))
        try Self.replace(scratch, "vendor/_build/static/lib/libqjs.a", with: original)
        #expect(try Self.staticCheck(scratch).status == 0)

        // A stamp that names another release than provenance.tsv: a later run built 0.19.0 and
        // stopped before it wrote provenance.tsv.
        let stamp = try Self.read(scratch, "vendor/_build/static/stamps/quickjs-ng")
        try Self.replace(scratch, "vendor/_build/static/stamps/quickjs-ng",
                         with: Data("quickjs-ng 0.19.0 0000 target=26.0 config=0000000000000000\n".utf8))
        let stamped = try Self.staticCheck(scratch)
        #expect(stamped.status == 1)
        #expect(stamped.output.contains("stamps/quickjs-ng says \"quickjs-ng 0.19.0 0000\""), "\(stamped.output)")
        try Self.replace(scratch, "vendor/_build/static/stamps/quickjs-ng", with: stamp)

        // SPIRV-Cross: a provenance line of another release and hash than Homebrew's keg holds.
        let provenance = try Self.read(scratch, "vendor/_build/static/provenance.tsv")
        let lines = String(decoding: provenance, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if fields.first == "spirv-cross", fields.count > 3 { fields[1] = "1.4.999.0"; fields[3] = "ffff" }
            return fields.joined(separator: "\t")
        }
        try Self.replace(scratch, "vendor/_build/static/provenance.tsv", with: Data(lines.joined(separator: "\n").utf8))
        let cross = try Self.staticCheck(scratch)
        #expect(cross.status == 1)
        #expect(cross.output.contains("provenance.tsv names 1.4.999.0"), "\(cross.output)")
        #expect(cross.output.contains("its archives differ from the recorded SHA-256"), "\(cross.output)")
        try Self.replace(scratch, "vendor/_build/static/provenance.tsv", with: provenance)

        // What a run that stopped half way leaves: no provenance.tsv, or no manifest.
        for file in ["provenance.tsv", "manifest.sha256"] {
            let kept = try Self.read(scratch, "vendor/_build/static/\(file)")
            try FileManager.default.removeItem(at: scratch.appendingPathComponent("vendor/_build/static/\(file)"))
            let partial = try Self.staticCheck(scratch)
            #expect(partial.status == 1, "\(file) missing: \(partial.output)")
            #expect(partial.output.contains("\(file) is missing"))
            try Self.replace(scratch, "vendor/_build/static/\(file)", with: kept)
        }
        #expect(try Self.staticCheck(scratch).status == 0)
    }

    @Test(.enabled(if: staticComplete, notBuilt)) func theCheckWantsRealLicenceTextsAndHonestPkgConfigFiles() throws {
        let scratch = try Self.makeRoot()
        defer { try? FileManager.default.removeItem(at: scratch) }
        // lz4's text is the BSD 2-Clause licence with its copyright line, not the repository's
        // summary that Homebrew's keg holds.
        let licence = String(decoding: try Self.read(scratch, "vendor/_build/static/licenses/lz4-LICENSE.txt"), as: UTF8.self)
        #expect(licence.contains("Copyright (C) 2011-"))
        #expect(licence.contains("Redistribution and use in source and binary forms"))
        #expect(licence.contains("Redistributions in binary form must reproduce the above"))
        let summary = "This repository uses 2 different licenses :\n- all files in the `lib` directory use a BSD 2-Clause license\n"
        try Self.replace(scratch, "vendor/_build/static/licenses/lz4-LICENSE.txt", with: Data(summary.utf8))
        let bare = try Self.staticCheck(scratch)
        #expect(bare.status == 1)
        #expect(bare.output.contains("lz4-LICENSE.txt holds no copyright notice"), "\(bare.output)")
        #expect(bare.output.contains("lz4-LICENSE.txt lacks \"Redistribution and use in source and binary forms\""))
        try Self.replace(scratch, "vendor/_build/static/licenses/lz4-LICENSE.txt", with: Data(licence.utf8))

        // A pkg-config file that names a library lib/ does not hold (SPIRV-Tools-shared.pc named
        // the dylib that was moved out).
        #expect(!FileManager.default.fileExists(atPath: scratch.appendingPathComponent("vendor/_build/static/lib/pkgconfig/SPIRV-Tools-shared.pc").path))
        try Self.replace(scratch, "vendor/_build/static/lib/pkgconfig/stale.pc",
                         with: Data("prefix=/x\nName: stale\nLibs: -L${prefix}/lib -lSPIRV-Tools-shared\n".utf8))
        let stale = try Self.staticCheck(scratch)
        #expect(stale.status == 1)
        #expect(stale.output.contains("stale.pc names -lSPIRV-Tools-shared, which is not in lib/"), "\(stale.output)")
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("vendor/_build/static/lib/pkgconfig/stale.pc"))
        #expect(try Self.staticCheck(scratch).status == 0)
    }

    @Test(.enabled(if: staticComplete, notBuilt)) func theSummaryOfTheMinimumSystemTellsTheTruth() throws {
        let scratch = try Self.makeRoot()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let clean = try Self.staticCheck(scratch)
        #expect(clean.output.contains("every object file of the archives: no newer"))
        let older = try Self.staticCheck(scratch, environment: ["DRIFTGLASS_STATIC_MIN_SYSTEM": "15.0"])
        #expect(older.status == 1)
        #expect(older.output.contains("the bundle's minimum is 15.0"))
        #expect(!older.output.contains("no newer"), "\(older.output)")
        #expect(older.output.contains("some object files of the archives need a newer system"))
    }

    @Test(.enabled(if: staticComplete, notBuilt)) func aLibraryIsBuiltAgainWhenOneItIsCompiledAgainstWas() throws {
        let scratch = try Self.makeRoot()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let script = scratch.appendingPathComponent("tools/static-libs.sh").path
        func stamp(_ name: String) throws -> String {
            let result = try Self.run([script, "--stamp", name])
            #expect(result.status == 0, "\(result.output)")
            return result.output
        }
        let glslang = try stamp("glslang"), brotli = try stamp("brotli"), tools = try stamp("spirv-tools")
        #expect(glslang.contains(" after=spirv-headers:") && glslang.contains(",spirv-tools:"), "\(glslang)")
        #expect(!brotli.contains("after="), "\(brotli)")
        // SPIRV-Tools built anew (another stamp): glslang's stamp changes with it, so the build
        // builds glslang again; brotli's does not.
        try Self.replace(scratch, "vendor/_build/static/stamps/spirv-tools", with: Data("spirv-tools 1.4.400.0 abcd target=26.0 config=0\n".utf8))
        #expect(try stamp("glslang") != glslang)
        #expect(try stamp("brotli") == brotli)
        // SPIRV-Headers built anew: both SPIRV-Tools and glslang change.
        try Self.replace(scratch, "vendor/_build/static/stamps/spirv-headers", with: Data("spirv-headers 1.4.400.0 abcd target=26.0 config=0\n".utf8))
        #expect(try stamp("spirv-tools") != tools)
        // A library it is compiled against that was never built stops the build instead of
        // passing for one that needs nothing.
        try FileManager.default.removeItem(at: scratch.appendingPathComponent("vendor/_build/static/stamps/spirv-tools"))
        let lost = try Self.run([script, "--stamp", "glslang"])
        #expect(lost.status == 1)
        #expect(lost.output.contains("the stamp of spirv-tools, which it is compiled against, is missing"), "\(lost.output)")
    }

    // MARK: engine/build-engine.sh --check

    @Test(.enabled(if: staticComplete && distComplete, "vendor/_build/static or the engine's dist/ is not built on this Mac"))
    func theEngineCheckTellsOtherStaticLibrariesFromOtherPatches() throws {
        let scratch = try Self.makeRoot()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let clean = try Self.engineCheck(scratch)
        try #require(clean.status == 0, "the copy of a dist/ that matches passes: \(clean.output)")

        // A new libqjs.a (a formula bump, then tools/static-libs.sh) with the dist/ of the old one.
        let archive = "vendor/_build/static/lib/libqjs.a"
        let original = try Self.read(scratch, archive)
        try Self.replace(scratch, archive, with: original + Data([0]))
        let relinked = try Self.engineCheck(scratch)
        #expect(relinked.status == 2, "\(relinked.output)")
        #expect(relinked.output.contains("compiled against other static libraries"))
        #expect(relinked.output.contains("archive libqjs.a"))
        try Self.replace(scratch, archive, with: original)

        // A header of the four changed (the archives the same): status 2 as well.
        let header = "vendor/_build/static/include/quickjs.h"
        let text = try Self.read(scratch, header)
        try Self.replace(scratch, header, with: text + Data("\n/* another release */\n".utf8))
        let reheaded = try Self.engineCheck(scratch)
        #expect(reheaded.status == 2, "\(reheaded.output)")
        #expect(reheaded.output.contains("headers "))
        try Self.replace(scratch, header, with: text)
        #expect(try Self.engineCheck(scratch).status == 0)

        // Another patch, the same static libraries: status 1 (the warning case of tools/build-app.sh).
        let patches = scratch.appendingPathComponent("Packages/SceneHostWM/engine/patches")
        let first = try #require(try FileManager.default.contentsOfDirectory(atPath: patches.path).filter { $0.hasSuffix(".patch") }.sorted().first)
        let patch = "Packages/SceneHostWM/engine/patches/\(first)"
        let body = try Self.read(scratch, patch)
        try Self.replace(scratch, patch, with: body + Data("\n".utf8))
        let repatched = try Self.engineCheck(scratch)
        #expect(repatched.status == 1, "\(repatched.output)")
        #expect(repatched.output.contains("another commit or other patches"))
        #expect(repatched.output.contains("its static libraries match"))
    }

    // MARK: engine/check-include-paths.sh

    @Test func theIncludeCheckRefusesHomebrewsIncludeFolder() throws {
        let scratch = try WMSupport.makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let checker = WMSupport.packageDirectory.appendingPathComponent("engine/check-include-paths.sh").path
        let ours = "/p/vendor/_build/static/include"
        let keg = "/opt/homebrew/Cellar/nlohmann-json/3.12.0/include"
        func ninja(_ includes: String) -> String {
            """
            rule CXX_COMPILER__wescene-renderer_unscanned_Release
              command = clang++ $DEFINES $INCLUDES $FLAGS -c $in -o $out

            build src/ScriptEngine.cpp.o: CXX_COMPILER__wescene-renderer_unscanned_Release /p/src/Scripting/ScriptEngine.cpp || order
              INCLUDES = \(includes)
              FLAGS = -O3 -fPIC

            build src/libwescene-renderer.a: CXX_STATIC_LIBRARY_LINKER__wescene-renderer_Release src/ScriptEngine.cpp.o
              LINK_FLAGS = -L/opt/homebrew/lib

            """
        }
        func check(_ text: String) throws -> Run {
            let file = scratch.appendingPathComponent("build.ninja")
            try Data(text.utf8).write(to: file)
            return try Self.run([checker, file.path, ours, keg])
        }
        // What the configure of increment 8 wrote first: Homebrew's include folder ahead of ours.
        let before = try check(ninja("-I/p/src -isystem /opt/homebrew/include -isystem \(ours)"))
        #expect(before.status == 1)
        #expect(before.output.contains("HOMEBREW INCLUDE: /opt/homebrew/include in the compile step of /p/src/Scripting/ScriptEngine.cpp"), "\(before.output)")
        // Attached spellings and other include options are read too.
        #expect(try check(ninja("-I/opt/homebrew/opt/quickjs-ng/include -isystem \(ours)")).status == 1)
        #expect(try check(ninja("-isystem/usr/local/include -isystem \(ours)")).status == 1)
        #expect(try check(ninja("-isystem \(ours) -idirafter /opt/homebrew/include")).status == 1)
        // The nlohmann-json keg (nlohmann/ only) is the one folder of Homebrew allowed; the link
        // line's -L is no include.
        let after = try check(ninja("-I/p/src -isystem \(keg) -isystem \(ours)"))
        #expect(after.status == 0, "\(after.output)")
        #expect(after.output.contains("1 compile steps read, 1 of them name \(ours), 0 Homebrew include directories"))
        // A configure in which no step names our include folder at all is no proof either.
        let none = try check(ninja("-I/p/src"))
        #expect(none.status == 1)
        #expect(none.output.contains("NO STEP names the static include folder"))
    }
}
