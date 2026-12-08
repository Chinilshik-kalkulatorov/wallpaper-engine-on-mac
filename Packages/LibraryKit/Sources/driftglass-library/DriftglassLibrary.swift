import Foundation
import LibraryCLI

/// Set by SIGINT and SIGTERM; `steam watch` ends after the look it is in.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    func stop() { lock.withLock { stopped = true } }
    var isStopped: Bool { lock.withLock { stopped } }
}

@main
enum DriftglassLibrary {
    static func main() async {
        let stopFlag = StopFlag()
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let signalQueue = DispatchQueue(label: "driftglass-library.signals")
        var signalSources: [DispatchSourceSignal] = []
        for number in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: number, queue: signalQueue)
            source.setEventHandler {
                if stopFlag.isStopped {
                    // A second signal ends the program at once. A copy that was under way stays
                    // in a staging folder, which the next import removes.
                    exit(130)
                }
                stopFlag.stop()
            }
            source.resume()
            signalSources.append(source)
        }

        var environment = LibraryCLI.Environment.process()
        let arguments = Array(CommandLine.arguments.dropFirst())
        let isWatch = arguments.contains("watch") && arguments.contains("steam")
        environment.shouldStop = { stopFlag.isStopped }
        if isWatch {
            // The watch prints as it goes.
            environment.liveOutput = { line in
                FileHandle.standardOutput.write(Data((line + "\n").utf8))
            }
        }
        let result = await LibraryCLI.run(arguments, environment: environment)
        if !isWatch {
            FileHandle.standardOutput.write(Data(result.output.utf8))
        }
        FileHandle.standardError.write(Data(result.errorOutput.utf8))
        withExtendedLifetime(signalSources) {}
        exit(result.exitCode)
    }
}
