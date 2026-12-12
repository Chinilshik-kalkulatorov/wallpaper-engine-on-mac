import Foundation
import Testing
import LibraryCLI
@testable import LibraryKit

/// The version of LibraryKit's two programs (docs/02-architecture.md, "Increment 11 contract",
/// "Versions"; 1.1.1 since the increment 13 contract), with the round in a round build.
@Suite struct VersionTests {
    @Test func theVersionIsOnePointZeroWithItsRound() {
        #expect(LibraryBuild.version == "1.1.1")
        // The release 1.1.1 (contract of increment 13): no round, `--version` prints the plain 1.1.1.
        #expect(LibraryBuild.round == "", "the release build carries no round")
        #expect(LibraryBuild.text == "1.1.1")
    }

    @Test func theLibraryToolPrintsItsVersionWithoutOpeningALibrary() async {
        let scratch = Scratch("version")
        defer { scratch.remove() }
        var environment = LibraryCLI.Environment()
        environment.libraryRoot = scratch.sub("library")
        environment.steamRoot = scratch.sub("no-steam")
        for spelling in ["--version", "version"] {
            let result = await LibraryCLI.run([spelling], environment: environment)
            #expect(result.exitCode == 0 && result.output == "driftglass-library \(LibraryBuild.text)\n" && result.errorOutput.isEmpty, "\(result.output) \(result.errorOutput)")
        }
        #expect(!FileManager.default.fileExists(atPath: scratch.sub("library").appendingPathComponent("library.sqlite").path))
    }

    @Test func theRowHelperPrintsItsVersionAndReadsNothingForIt() {
        let scratch = Scratch("version-row")
        defer { scratch.remove() }
        var environment = SteamRowCommand.Environment(variables: [:], executablePath: "/tmp/build/driftglass-steamrow")
        environment.realSteamRoot = scratch.sub("not-the-real-root")
        environment.defaultSupportDirectory = scratch.sub("default-support")
        environment.steamIsRunning = { Issue.record("the process table was asked for --version"); return true }
        let said = SteamRowCommand.run(["--version"], environment: environment)
        #expect(said.exitCode == 0 && said.output == "driftglass-steamrow \(LibraryBuild.text)\n")
        // Together with a command it is not the version question: a usage error, as JSON.
        let mixed = SteamRowCommand.run(["status", "--version"], environment: environment)
        #expect(mixed.exitCode == 1 && mixed.output.contains("\"failed\"") && mixed.output.contains("usage"))
        #expect(!FileManager.default.fileExists(atPath: scratch.sub("default-support").path) || ((try? FileManager.default.contentsOfDirectory(atPath: scratch.sub("default-support").path)) ?? []).isEmpty)
    }
}
