import Foundation
import LibraryKit

// driftglass-steamugc: one-click subscribe and unsubscribe through the owner's own Steam client
// (1.1.0 contract, rule 1).
//
//   driftglass-steamugc subscribe|unsubscribe|state <id>... [--follow <id>] --json
//   driftglass-steamugc count|subscribed [--json]
//
// One JSON object per line on standard output; exit 0 ok, 3 steam-not-running, 4 library-missing,
// library-untrusted or interface-missing, 5 init-failed, 6 timeout, 1 otherwise. Everything it does
// is `SteamUGCCommand` of LibraryKit; this file only hands over the command line. The bundle signs
// it with `steamugc.entitlements` (disable-library-validation only), next to this file.
let exitCode = SteamUGCCommand.run(Array(CommandLine.arguments.dropFirst()), environment: .process()) { line in
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}
exit(exitCode)
