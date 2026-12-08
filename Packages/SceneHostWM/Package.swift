// swift-tools-version: 6.0
import PackageDescription

// driftglass-scenehost-wm: scene-host protocol v1 (Packages/SceneHostKit) on the WallpaperMachine
// engine core (GPL-3.0-only). The executable links the engine's static libraries, so the binary is
// a GPL-3.0 program; it runs only as its own process behind the protocol. This package holds only
// source written here: the engine is built from its pinned commit by engine/build-engine.sh into
// vendor/_build/WallpaperMachine/dist, which must exist before `swift build`, against the static
// libraries tools/static-libs.sh makes in vendor/_build/static (increment 8), which must exist too.
//
// Command Line Tools only: no Xcode plugins, no resources.
let dist = "\(Context.packageDirectory)/../../vendor/_build/WallpaperMachine/dist"
// quickjs-ng, lz4, libpng and brotli as static archives: the host loads nothing of Homebrew.
let staticLibs = "\(Context.packageDirectory)/../../vendor/_build/static/lib"

// The engine's C headers (SceneWallpaperBindings.h and our two patch headers).
let engineHeaders = "\(dist)/include/Engine"
let engineCSettings: [CSetting] = [.unsafeFlags(["-I", engineHeaders])]
let engineSwiftSettings: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I", "-Xcc", engineHeaders])]

// The link line of the engine audit (docs/engines/wallpapermachine.md, section 5): the 19 static
// libraries of dist/lib, the five static libraries of tools/static-libs.sh (named by their full
// path, so that no search path can turn one into a dynamic library), three system libraries and
// the frameworks.
// No -force_load (the engine's own CMake uses it for the Rust library, which drags all of Rust's
// standard library in, sockets and process spawning included) and with dead stripping, so the
// binary imports only what the engine really calls. `engine/check-imports.sh` proves it.
let engineLibraries = [
    "wescene-renderer", "wpMetalRender", "wpRenderCommon", "wpScene", "wpParticle", "wpRGraph", "wpAudio",
    "wpLooper", "wpTimer", "wpUtils", "wmMediaApple", "wmSound", "wmMedia", "wmSurface", "stb_vorbis",
    "msdfgen", "harfbuzz", "freetype", "wm_shader",
]
let engineFrameworks = [
    "Foundation", "AppKit", "Metal", "MetalFX", "QuartzCore", "CoreVideo", "CoreMedia", "CoreGraphics",
    "CoreText", "CoreFoundation", "CoreAudio", "AudioToolbox", "AudioUnit", "Accelerate", "IOSurface",
    "VideoToolbox", "ImageIO",
]
let staticLibraries = ["qjs", "lz4", "png16", "brotlidec", "brotlicommon"]
let engineLinkerSettings: [LinkerSetting] =
    [.unsafeFlags(engineLibraries.map { "\(dist)/lib/lib\($0).a" } + staticLibraries.map { "\(staticLibs)/lib\($0).a" }
        + ["-Xlinker", "-dead_strip"])]
    + ["z", "bz2", "c++"].map { LinkerSetting.linkedLibrary($0) }
    + engineFrameworks.map { LinkerSetting.linkedFramework($0) }

let package = Package(
    name: "SceneHostWM",
    // The engine libraries are built for the macOS of this Mac (the default of its SDK), and so is the host.
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "driftglass-scenehost-wm", targets: ["driftglass-scenehost-wm"]),
    ],
    dependencies: [
        .package(path: "../SceneHostKit"),
    ],
    targets: [
        // The engine's C interface as a module, plus two small C helpers. No engine source.
        .target(name: "CWallpaperMachine", cSettings: engineCSettings),
        // Everything that needs no engine: project.json, the load report, the surface rules.
        // The tests link this, never the engine.
        .target(
            name: "SceneHostWMSupport",
            dependencies: [.product(name: "SceneHostRuntime", package: "SceneHostKit")]
        ),
        .executableTarget(
            name: "driftglass-scenehost-wm",
            dependencies: [
                "CWallpaperMachine", "SceneHostWMSupport",
                .product(name: "SceneHostRuntime", package: "SceneHostKit"),
                // The audio ring's reader and the synthetic sources (increment 6).
                .product(name: "SceneHostAudio", package: "SceneHostKit"),
            ],
            swiftSettings: engineSwiftSettings,
            linkerSettings: engineLinkerSettings
        ),
        // Tests run through tools/swift-test.sh. They start the built host through SceneHostClient.
        .testTarget(
            name: "SceneHostWMTests",
            dependencies: [
                "SceneHostWMSupport", "driftglass-scenehost-wm",
                .product(name: "SceneHostKit", package: "SceneHostKit"),
                // The development viewer as a second, independent client process.
                .product(name: "scenehost-view", package: "SceneHostKit"),
            ],
            exclude: ["Fixtures"]
        ),
    ]
)
