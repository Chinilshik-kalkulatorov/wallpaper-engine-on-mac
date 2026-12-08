// driftglass-scenehost-wm: scene-host protocol v1 on the WallpaperMachine engine core.
// Requests on standard input, events on standard output, log on standard error.
//
// This program links the engine's static libraries (GPL-3.0-only) and is therefore a GPL-3.0
// program (see LICENSE and PROVENANCE.md). It runs only as its own process, started by a client.
import Foundation
import SceneHostRuntime

func usageError(_ text: String) -> Never {
    FileHandle.standardError.write(Data("driftglass-scenehost-wm: \(text)\n".utf8))
    exit(64)
}

let arguments = Array(CommandLine.arguments.dropFirst())
// A tool mode, not a host: the engine's audio analysis on a synthetic source.
if arguments.first == "--audio-probe" { AudioProbe.run(arguments) }
if arguments == ["--version"] {
    print("driftglass-scenehost-wm \(WMHost.hostVersion) (engine \(WMHost.engineName) \(WMHost.engineVersion))")
    exit(0)
}
if arguments.contains("--help") || arguments.contains("-h") {
    print("""
        usage: driftglass-scenehost-wm --rendezvous <name> [options]
               driftglass-scenehost-wm --audio-probe <source> [--blocks <n>]
               driftglass-scenehost-wm --version
        \(HostOptions.usage)
        \(WMHostSettings.usage)
        \(AudioProbe.usage)
        Speaks scene-host protocol v1 (see Packages/SceneHostKit/README.md). It is started by a
        client (SceneHostClient, scenehost-view), not by hand.
        """)
    exit(0)
}

var settings = WMHostSettings()
do {
    let (options, rest) = try HostOptions.parse(arguments)
    settings.options = options
    var index = 0
    while index < rest.count {
        let argument = rest[index]
        func value() -> String {
            index += 1
            guard index < rest.count else { usageError("\(argument) needs a value") }
            return rest[index]
        }
        switch argument {
        case "--load-timeout":
            let text = value()
            guard let seconds = Double(text), seconds > 0, seconds <= 600 else { usageError("\(argument): cannot use \"\(text)\"") }
            settings.loadTimeLimit = seconds
        case "--stop-timeout":
            let text = value()
            guard let seconds = Double(text), seconds > 0, seconds <= 600 else { usageError("\(argument): cannot use \"\(text)\"") }
            settings.stopTimeLimit = seconds
        case "--footprint-budget":
            let text = value()
            guard let megabytes = UInt64(text), megabytes <= 65536 else { usageError("\(argument): cannot use \"\(text)\"") }
            settings.footprintBudget = megabytes << 20
        case "--raster":
            let text = value()
            guard text == "display" || text == "canvas" else { usageError("\(argument): cannot use \"\(text)\"") }
            settings.displayRaster = text == "display"
        case "--report-ports":
            let text = value()
            guard let seconds = Double(text), seconds >= 1, seconds <= 3600 else { usageError("\(argument): cannot use \"\(text)\"") }
            settings.reportPortsEvery = seconds
        case "--every-frame":
            settings.everyFrame = true
        case "--post-processing":
            let text = value()
            guard text == "enabled" || text == "ultra" else { usageError("\(argument): cannot use \"\(text)\"") }
            settings.postProcessingUltra = text == "ultra"
        case "--pipeline-archive":
            settings.pipelineArchive = true
        default:
            usageError("unknown argument \(argument)")
        }
        index += 1
    }
} catch {
    usageError("\(error)")
}
WMHost(settings: settings).run()
