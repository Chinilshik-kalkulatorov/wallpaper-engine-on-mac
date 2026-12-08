// swift-tools-version: 6.0
import PackageDescription

// The scene-host protocol (v1), the IOSurface frame transport, the client that the agent uses to
// run a scene host, a host-side runtime for hosts written in Swift, a test host without any engine
// and the development viewer. No third-party code.
// Builds with Command Line Tools only: no Xcode plugins, no resources.
let package = Package(
    name: "SceneHostKit",
    platforms: [.macOS(.v15)],
    products: [
        // Client side: SceneHostClient and SceneSurfaceLayer. What the agent links.
        .library(name: "SceneHostKit", targets: ["SceneHostKit"]),
        // Host side: the protocol loop, frame timer and surface pool for a host written in Swift.
        .library(name: "SceneHostRuntime", targets: ["SceneHostRuntime"]),
        // The audio ring (increment 6): writer, reader, control fields, a feeder for hosts and the
        // synthetic test sources. Foundation and Darwin only. The agent and its audio helper link it.
        .library(name: "SceneHostAudio", targets: ["SceneHostAudio"]),
        .executable(name: "scenehost-test", targets: ["scenehost-test"]),
        .executable(name: "scenehost-view", targets: ["scenehost-view"]),
    ],
    targets: [
        // The Mach message that carries IOSurface ports, in plain C so a C++ host can reuse it.
        .target(name: "CSceneHostTransport", linkerSettings: [.linkedLibrary("bsm")]),
        // Message types, the JSON-lines codec and the surface rules shared by both sides.
        .target(name: "SceneHostProtocol", dependencies: ["CSceneHostTransport"]),
        // The layout of the audio ring in plain C (dg_audio_ring.h), so a C or C++ host can read it.
        .target(name: "CSceneHostAudio"),
        .target(name: "SceneHostAudio", dependencies: ["CSceneHostAudio"]),
        .target(name: "SceneHostKit", dependencies: ["SceneHostProtocol", "SceneHostAudio"]),
        .target(name: "SceneHostRuntime", dependencies: ["SceneHostProtocol", "SceneHostAudio"]),
        // A host with a generated moving pattern and switches to misbehave on purpose.
        .executableTarget(name: "scenehost-test", dependencies: ["SceneHostRuntime"]),
        // Development viewer: headless PNG capture or a small window.
        .executableTarget(name: "scenehost-view", dependencies: ["SceneHostKit"]),
        // Tests run through tools/swift-test.sh. Depending on the executables makes sure they are
        // built before the tests start them.
        .testTarget(name: "SceneHostKitTests",
                    dependencies: ["SceneHostKit", "SceneHostRuntime", "SceneHostAudio", "scenehost-test", "scenehost-view"]),
    ]
)
