// driftglass-scenehost-mirage: scene-host protocol v1 on top of the vendored mirage engine.
// Requests on standard input, events on standard output, log on standard error.
import Foundation
import SceneHostMirageCore
import SceneHostRuntime

@main
enum MirageHostMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--version"] {
            print("driftglass-scenehost-mirage \(MirageEngine.hostVersion) (mirage \(MirageEngine.engineVersion))")
            exit(0)
        }
        if arguments.contains("--help") || arguments.contains("-h") {
            print("""
                driftglass-scenehost-mirage \(MirageEngine.hostVersion) (mirage \(MirageEngine.engineVersion))
                usage: driftglass-scenehost-mirage --rendezvous <name> [options]
                \(HostOptions.usage)
                Speaks scene-host protocol v1 (see Packages/SceneHostKit/README.md). It is started by a
                client (SceneHostClient, scenehost-view), not by hand.
                """)
            exit(0)
        }
        do {
            let (options, rest) = try HostOptions.parse(arguments)
            guard rest.isEmpty else {
                FileHandle.standardError.write(Data("driftglass-scenehost-mirage: unknown argument \(rest[0])\n".utf8))
                exit(64)
            }
            let engine = MirageEngine()
            let runtime = SceneHostRuntime(engine: engine, options: options)
            engine.log = { [runtime] level, text in runtime.log(level, text) }
            runtime.run()
        } catch {
            FileHandle.standardError.write(Data("driftglass-scenehost-mirage: \(error)\n".utf8))
            exit(64)
        }
    }
}
