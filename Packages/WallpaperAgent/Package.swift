// swift-tools-version: 6.0
import PackageDescription

// The agent that owns the desktop-level wallpaper windows, and its command-line client.
// Builds with Command Line Tools only: no Xcode plugins, no resources, no asset catalogs.
let package = Package(
    name: "WallpaperAgent",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AgentCore", targets: ["AgentCore"]),
        .library(name: "AgentRenderers", targets: ["AgentRenderers"]),
        .executable(name: "driftglass-agent", targets: ["driftglass-agent"]),
        .executable(name: "driftglassctl", targets: ["driftglassctl"]),
        // The audio helper: the executable of `Driftglass Audio.app` (increment 6).
        .executable(name: "driftglass-audio", targets: ["driftglass-audio"]),
        .library(name: "AudioCore", targets: ["AudioCore"]),
        .library(name: "AudioCapture", targets: ["AudioCapture"]),
    ],
    dependencies: [
        // Wallpaper Engine formats: item kind, payload, user properties, presets, safe paths.
        .package(path: "../WEKit"),
        // The scene-host protocol and its client. No engine code: engines live in host processes.
        .package(path: "../SceneHostKit"),
    ],
    targets: [
        // Everything that does not need a screen: protocol, policy, item resolution, properties,
        // the renderer interface, web path and range rules, cache, socket.
        .target(name: "AgentCore", dependencies: [.product(name: "WEKit", package: "WEKit")]),
        // The renderers behind the interface: video (AVFoundation), web (WKWebView) and scene (the
        // client of a scene-host process).
        .target(name: "AgentRenderers", dependencies: ["AgentCore", "AudioCore", .product(name: "SceneHostKit", package: "SceneHostKit"),
                                                       // The colour tables of the image filter (TEX volumes).
                                                       .product(name: "WEKit", package: "WEKit")]),
        .executableTarget(name: "driftglass-agent", dependencies: ["AgentCore", "AgentRenderers", "AudioCore",
                                                                  .product(name: "SceneHostAudio", package: "SceneHostKit")]),
        // Audio response (increment 6), what the agent and the helper share: the sink and the
        // in-process ring, the analysis (Accelerate), the synthetic sources, the link to the
        // helper, demand and the interlock. No Core Audio device is opened in it.
        // It writes and reads the shared ring of SceneHostKit (`SceneHostAudio`: Foundation and
        // Darwin only, no engine).
        .target(name: "AudioCore", dependencies: [.product(name: "SceneHostAudio", package: "SceneHostKit")]),
        // The helper's capture: the Core Audio process tap behind `TapBackend`, the engine around
        // it, the private TCC functions, the helper's life. Only `driftglass-audio` links it.
        .target(name: "AudioCapture", dependencies: ["AudioCore"]),
        .executableTarget(name: "driftglass-audio", dependencies: ["AudioCapture", "AudioCore",
                                                                  .product(name: "SceneHostAudio", package: "SceneHostKit")]),
        .executableTarget(name: "driftglassctl", dependencies: ["AgentCore"]),
        // Tests run through tools/swift-test.sh, which adds the framework path of the Command Line
        // Tools and switches the broken _Testing_Foundation cross-import overlay off.
        .testTarget(name: "AgentCoreTests", dependencies: ["AgentCore"]),
        // The audio parts with fakes: no test opens a tap, starts the helper or asks for a
        // permission.
        .testTarget(name: "AudioTests", dependencies: ["AudioCore", "AudioCapture",
                                                       .product(name: "SceneHostAudio", package: "SceneHostKit")]),
        // Depending on the executables makes sure they are built before the tests start them:
        // the agent and its client for the end-to-end tests, and the engine-less test host of
        // SceneHostKit for the scene renderer. (The mirage host is a package of its own that
        // cannot be a dependency here, because its engine has a module called WEKit too; its
        // tests are skipped, visibly, until `Packages/SceneHostMirage` has been built.)
        .testTarget(name: "AgentRenderersTests",
                    dependencies: ["AgentCore", "AgentRenderers", "AudioCore", "driftglass-agent", "driftglassctl",
                                   .product(name: "SceneHostKit", package: "SceneHostKit"),
                                   .product(name: "scenehost-test", package: "SceneHostKit")]),
    ]
)
