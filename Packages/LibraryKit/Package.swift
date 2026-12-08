// swift-tools-version: 6.0
import PackageDescription

// The library of Driftglass: the store (SQLite + FTS5), import by copying, the read-only Steam
// bridge, the Steam client's Workshop, Workshop metadata, wanted lists, the `driftglass-library`
// command and the row helper `driftglass-steamrow`.
// Builds with Command Line Tools only. SQLite is the system library (module SQLite3 of the SDK).
let package = Package(
    name: "LibraryKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LibraryKit", targets: ["LibraryKit"]),
        .library(name: "LibraryCLI", targets: ["LibraryCLI"]),
        .executable(name: "driftglass-library", targets: ["driftglass-library"]),
        .executable(name: "driftglass-steamrow", targets: ["driftglass-steamrow"]),
    ],
    dependencies: [
        .package(path: "../WEKit"),
    ],
    targets: [
        .target(
            name: "LibraryKit",
            dependencies: [.product(name: "WEKit", package: "WEKit")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // The commands of `driftglass-library`, as a library so that tests can run them in-process.
        .target(name: "LibraryCLI", dependencies: ["LibraryKit"]),
        .executableTarget(name: "driftglass-library", dependencies: ["LibraryCLI"]),
        // The row helper: the only program that writes into a Steam folder (`SteamRowGate`).
        .executableTarget(name: "driftglass-steamrow", dependencies: ["LibraryKit"]),
        // Tests run through tools/swift-test.sh (Swift Testing, no XCTest).
        .testTarget(name: "LibraryKitTests", dependencies: ["LibraryKit", "LibraryCLI", .product(name: "WEKit", package: "WEKit")]),
    ],
    swiftLanguageModes: [.v6]
)
