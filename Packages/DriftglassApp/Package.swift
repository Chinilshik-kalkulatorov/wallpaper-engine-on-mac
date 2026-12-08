// swift-tools-version: 6.0
import PackageDescription

// The window app of Driftglass. Builds with Command Line Tools only: no Xcode plugins, no
// resources, no asset catalogs. tools/build-app.sh assembles build/Driftglass.app from it.
let package = Package(
    name: "DriftglassApp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DriftglassCore", targets: ["DriftglassCore"]),
        .executable(name: "Driftglass", targets: ["Driftglass"]),
    ],
    dependencies: [
        .package(path: "../LibraryKit"),
        // Read-only use: the declared user properties of a wallpaper that is not on a display.
        .package(path: "../WEKit"),
    ],
    targets: [
        // Everything that needs no window: the string table, the control-socket client, the door to
        // the library (LibraryKit: store, import, Steam bridge, Workshop metadata), the launch
        // facts, the launchd job, the model behind the window.
        .target(name: "DriftglassCore", dependencies: [.product(name: "LibraryKit", package: "LibraryKit"),
                                                       .product(name: "WEKit", package: "WEKit")]),
        // AppKit: the window, the menus, the diagnostics window, the self-test.
        // LibraryKit is named for the types of the Workshop catalogue the grid of «Мастерская» draws.
        .executableTarget(name: "Driftglass", dependencies: ["DriftglassCore", .product(name: "LibraryKit", package: "LibraryKit")]),
        // Tests run through tools/swift-test.sh (Swift Testing, no XCTest).
        .testTarget(name: "DriftglassCoreTests", dependencies: ["DriftglassCore", .product(name: "LibraryKit", package: "LibraryKit")]),
    ],
    swiftLanguageModes: [.v6]
)
