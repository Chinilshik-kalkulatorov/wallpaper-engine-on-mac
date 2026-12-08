import Foundation
import WEToolCore

// The commands live in WEToolCore; this file only connects them to the process.
let result = WETool.run(Array(CommandLine.arguments.dropFirst()))
if !result.output.isEmpty { FileHandle.standardOutput.write(Data(result.output.utf8)) }
if !result.errorOutput.isEmpty { FileHandle.standardError.write(Data(result.errorOutput.utf8)) }
exit(result.exitCode)
