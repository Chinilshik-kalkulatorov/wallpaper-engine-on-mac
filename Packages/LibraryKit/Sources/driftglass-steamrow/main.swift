import Foundation
import LibraryKit

// driftglass-steamrow: the row helper (amendment of 2026-12-02 to the increment 11 contract).
//
//   driftglass-steamrow status|patch|unpatch [--steam-root <path>] [--if-needed] --json
//
// Prints one JSON object and exits 0 (ok, already, patched, unpatched), 3 (steam-running),
// 4 (not-installed), 5 (format-changed) or 1. Everything it does is `SteamRowGate` of LibraryKit;
// this file only hands over the command line.
let outcome = SteamRowCommand.run(Array(CommandLine.arguments.dropFirst()), environment: .process())
FileHandle.standardOutput.write(Data(outcome.output.utf8))
exit(outcome.exitCode)
