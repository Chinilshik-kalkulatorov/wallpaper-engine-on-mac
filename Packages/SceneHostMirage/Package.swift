// swift-tools-version: 6.0
import PackageDescription

// The scene host built on the vendored mirage engine (MIT, vendor/mirage): the executable
// driftglass-scenehost-mirage speaks scene-host protocol v1 (Packages/SceneHostKit) and renders
// Wallpaper Engine scenes into IOSurfaces. No window, no network, no audio capture.
//
// The engine's library is also called WEKit. It is NOT Driftglass's Packages/WEKit, and this
// package must never depend on that one.
//
// The engine's C shim (vendor/mirage, module CShaderTools) needs the headers of glslang and
// SPIRV-Cross at compile time and their libraries at link time in every target that imports
// MirageRender. Since increment 8 nothing of it is loaded at run time:
//   - glslang and the SPIRV-Tools it calls are the static archives of tools/static-libs.sh
//     (vendor/_build/static/lib), named here by their full paths. The module map of vendor/mirage
//     asks for "glslang" and "glslang-default-resource-limits" by auto-linking, which the linker
//     considers only after the command line: the archives named here have then defined every
//     symbol, and Homebrew's dynamic glslang is never loaded (otool -L of the host shows it).
//   - SPIRV-Cross is Homebrew's own static archives, as before (the module map, -L below).
//   - The headers are Homebrew's (vendor/mirage compiles with -I/opt/homebrew/include, and so do
//     these targets): the same release as the archives, checked byte for byte by
//     tools/static-libs.sh --check.
// The archives are built for the bundle's minimum system (macOS 26.0), and so is this host.
let brewPrefix = "/opt/homebrew"
let staticLibs = "\(Context.packageDirectory)/../../vendor/_build/static/lib"
let staticArchives = ["glslang", "glslang-default-resource-limits", "SPIRV-Tools-opt", "SPIRV-Tools"]
let brewSwiftSettings: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I\(brewPrefix)/include"])]
let brewLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(staticArchives.map { "\(staticLibs)/lib\($0).a" } + ["-L\(brewPrefix)/lib"]),
    .linkedLibrary("c++"),
]

let package = Package(
    name: "SceneHostMirage",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "driftglass-scenehost-mirage", targets: ["driftglass-scenehost-mirage"]),
    ],
    dependencies: [
        .package(path: "../SceneHostKit"),
        .package(name: "MirageEngine", path: "../../vendor/mirage"),
    ],
    targets: [
        // The engine adapter: a SceneEngine on top of mirage's renderer.
        .target(
            name: "SceneHostMirageCore",
            dependencies: [
                .product(name: "SceneHostRuntime", package: "SceneHostKit"),
                .product(name: "WEKit", package: "MirageEngine"),
                .product(name: "MirageRender", package: "MirageEngine"),
            ],
            swiftSettings: brewSwiftSettings,
            linkerSettings: brewLinkerSettings
        ),
        .executableTarget(
            name: "driftglass-scenehost-mirage",
            dependencies: ["SceneHostMirageCore"],
            swiftSettings: brewSwiftSettings,
            linkerSettings: brewLinkerSettings
        ),
        // Tests run through tools/swift-test.sh. They start the built host through SceneHostClient.
        .testTarget(
            name: "SceneHostMirageTests",
            dependencies: [
                "SceneHostMirageCore",
                "driftglass-scenehost-mirage",
                .product(name: "SceneHostKit", package: "SceneHostKit"),
                .product(name: "WEKit", package: "MirageEngine"),
                .product(name: "MirageRender", package: "MirageEngine"),
            ],
            exclude: ["Fixtures"],
            swiftSettings: brewSwiftSettings,
            linkerSettings: brewLinkerSettings
        ),
    ]
)
