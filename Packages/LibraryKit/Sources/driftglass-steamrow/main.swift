import Foundation
import LibraryKit

// driftglass-steamrow: the row helper (amendment of 2026-12-02 to the increment 11 contract; 1.1.1).
//
//   driftglass-steamrow status|patch|unpatch [--steam-root <path>] [--if-needed] --json
//   driftglass-steamrow watch [--steam-root <path>] [--support-dir <path>] [--bundle <path>]
//   driftglass-steamrow service install|remove|status --json [--label <label>] [--support <dir>] [--launch-agents <dir>] [--steam-root <dir>] [--reload]
//
// status, patch, unpatch and service print one JSON object; see the README for their exit codes.
// watch is the keeper (WatchLoop.swift): it runs until TERM or INT (exit 0), until the setting
// `keep` is off (exit 0), and ends with 1 on a refused command line. Everything else is
// `SteamRowGate`, `SteamRowKeeper` and `SteamRowService` of LibraryKit.
let arguments = Array(CommandLine.arguments.dropFirst())
if SteamRowWatch.isWatch(arguments) {
    exit(runWatch(arguments))
}
let outcome = SteamRowCommand.run(arguments, environment: .process())
FileHandle.standardOutput.write(Data(outcome.output.utf8))
exit(outcome.exitCode)
