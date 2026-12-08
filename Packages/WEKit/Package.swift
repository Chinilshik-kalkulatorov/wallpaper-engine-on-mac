// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WEKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WEKit", targets: ["WEKit"]),
        .executable(name: "wetool", targets: ["wetool"]),
    ],
    targets: [
        // Vendored single-header BC1/BC2/BC3/BC7 software decoder (MIT or Unlicense). See PROVENANCE.md.
        .target(name: "CBCDec", exclude: ["LICENSE.bcdec.txt"]),
        // Wallpaper Engine formats: project.json, PKG, TEX, static scene summary.
        .target(name: "WEKit", dependencies: ["CBCDec"]),
        // The command implementations of `wetool`, as a library so that tests can run them in-process.
        .target(name: "WEToolCore", dependencies: ["WEKit"]),
        .executableTarget(name: "wetool", dependencies: ["WEToolCore"]),
        .testTarget(name: "WEKitTests", dependencies: ["WEKit", "WEToolCore"]),
    ],
    swiftLanguageModes: [.v6]
)
