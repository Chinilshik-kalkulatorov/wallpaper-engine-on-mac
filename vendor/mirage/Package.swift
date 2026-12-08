// swift-tools-version: 6.0
// Driftglass manifest for the vendored mirage engine (see PROVENANCE.md). Not the upstream manifest:
// only the two library modules a scene host links are built; the Mirage app, its web view and the
// wetool command are not vendored.
//
// The sources stay in Swift language mode 5, as upstream wrote them. Our own packages are in
// language mode 6 and import these modules with @preconcurrency.
import PackageDescription

// glslang (dynamic libraries) and SPIRV-Cross (static libraries) come from Homebrew on this Mac.
let brewPrefix = "/opt/homebrew"
let brewSwiftSettings: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I\(brewPrefix)/include"])]
let brewLinkerSettings: [LinkerSetting] = [.unsafeFlags(["-L\(brewPrefix)/lib"]), .linkedLibrary("c++")]

let package = Package(
    name: "MirageEngine",
    platforms: [.macOS(.v15)],
    products: [
        // Named WEKit upstream. It is NOT Driftglass's own Packages/WEKit; a process links one or
        // the other, never both.
        .library(name: "WEKit", targets: ["WEKit"]),
        .library(name: "MirageRender", targets: ["MirageRender"]),
    ],
    targets: [
        // C bindings for glslang and SPIRV-Cross (GLSL -> SPIR-V -> MSL).
        .systemLibrary(name: "CShaderTools", path: "Sources/CShaderTools"),
        // Wallpaper Engine formats, the shader preprocessor and the script engine (JavaScriptCore).
        .target(name: "WEKit", path: "Sources/WEKit"),
        // The Metal scene renderer.
        .target(
            name: "MirageRender",
            dependencies: ["WEKit", "CShaderTools"],
            path: "Sources/MirageRender",
            swiftSettings: brewSwiftSettings,
            linkerSettings: brewLinkerSettings
        ),
    ],
    swiftLanguageModes: [.v5]
)
