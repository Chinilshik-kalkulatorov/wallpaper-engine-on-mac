import AppKit
import CoreImage
import Foundation
import Testing
@testable import AgentCore
@testable import AgentRenderers

/// The colour settings and the image filter the agent draws itself (increment 6): the arithmetic
/// of Wallpaper Engine's `ccsimple` pass, the Core Image kernel that does it, the colour tables,
/// and what the video and web renderers hand the window.
@Suite("Colour pass")
@MainActor
struct ColourPassTests {
    func options(_ changes: OptionChanges) -> PlaybackOptions { changes.resolved(defaultFPS: 30) }

    /// One sRGB colour through the filters, in a Core Image context like the one that renders the
    /// window (linear working space), out as sRGB.
    func through(_ filters: [CIFilter], red: Double, green: Double, blue: Double) -> (Double, Double, Double) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var image = CIImage(color: CIColor(red: red, green: green, blue: blue, alpha: 1, colorSpace: space)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
        for filter in filters {
            filter.setValue(image, forKey: kCIInputImageKey)
            image = filter.outputImage!
        }
        var pixel = [Float](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf,
                           colorSpace: space)
        return (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }

    @Test func atTheDefaultsNothingIsMade() {
        #expect(ColourPass.filters(for: options(OptionChanges()), table: nil).isEmpty)
        #expect(ColourPass.filters(for: options(OptionChanges(color: true)), table: nil).isEmpty, "50 everywhere")
        #expect(ColourPass.filters(for: options(OptionChanges(brightness: 100)), table: nil).isEmpty, "the sliders need color")
        let table = ColourTable(name: "t", size: 2, cube: [Float](repeating: 0.5, count: 32))
        #expect(ColourPass.filters(for: options(OptionChanges(filter: "t", filterStrength: 0)), table: table).isEmpty)
        #expect(ColourPass.filters(for: options(OptionChanges(color: true, hue: 75)), table: nil).count == 1)
        #expect(ColourPass.filters(for: options(OptionChanges(filter: "t")), table: table).count == 1)
    }

    /// The arithmetic of `ccsimple`: brightness scales the HSV value by (b/50)², contrast mixes
    /// with 0.5 by (c/50)^0.5, saturation scales the HSV saturation by (s/50)^0.5, hue turns by
    /// h/100 − 0.5.
    @Test func theArithmeticIsThatOfCcsimple() {
        func near(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ tolerance: Double = 0.002) -> Bool {
            abs(a.0 - b.0) < tolerance && abs(a.1 - b.1) < tolerance && abs(a.2 - b.2) < tolerance
        }
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, brightness: 100)), red: 0.2, green: 0.1, blue: 0.05), (0.8, 0.4, 0.2)))
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, brightness: 25)), red: 0.8, green: 0.4, blue: 0.2), (0.2, 0.1, 0.05)))
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, saturation: 0)), red: 0.8, green: 0.4, blue: 0.2), (0.8, 0.8, 0.8)))
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, contrast: 0)), red: 0.8, green: 0.4, blue: 0.2), (0.5, 0.5, 0.5)))
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, hue: 75)), red: 1, green: 0, blue: 0), (0.5, 1, 0)), "a quarter turn on")
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, hue: 25)), red: 1, green: 0, blue: 0), (0.5, 0, 1)), "a quarter turn back")
        #expect(near(ColourPass.apply(options(OptionChanges(color: true, hue: 100)), red: 1, green: 0, blue: 0), (0, 1, 1)), "half a turn")
    }

    /// The colour cube the window draws with does the same (within the grid's interpolation).
    @Test func theCubeDoesWhatTheArithmeticSays() throws {
        let cases: [(OptionChanges, (Double, Double, Double))] = [
            (OptionChanges(color: true, brightness: 100), (0.2, 0.1, 0.05)),
            (OptionChanges(color: true, saturation: 0), (0.8, 0.4, 0.2)),
            (OptionChanges(color: true, contrast: 20, saturation: 70), (0.8, 0.4, 0.2)),
            (OptionChanges(color: true, hue: 75), (1, 0, 0)),
            (OptionChanges(color: true, hue: 25), (0.3, 0.6, 0.9)),
            (OptionChanges(color: true, brightness: 60, contrast: 40, saturation: 30, hue: 62), (0.25, 0.5, 0.75)),
        ]
        for (changes, colour) in cases {
            let expected = ColourPass.apply(options(changes), red: colour.0, green: colour.1, blue: colour.2)
            let got = through(ColourPass.filters(for: options(changes), table: nil), red: colour.0, green: colour.1, blue: colour.2)
            let apart = max(abs(got.0 - min(1, expected.0)), abs(got.1 - min(1, expected.1)), abs(got.2 - min(1, expected.2)))
            #expect(apart < 0.03, "\(changes): \(got) against \(expected)")
        }
    }

    /// A table mixed by its strength: an inverting table at half strength gives 0.5 everywhere.
    @Test func aTableIsMixedByItsStrength() throws {
        var cube: [Float] = []
        for blue in 0..<4 { for green in 0..<4 { for red in 0..<4 { cube += [1 - Float(red) / 3, 1 - Float(green) / 3, 1 - Float(blue) / 3, 1] } } }
        let table = ColourTable(name: "invert", size: 4, cube: cube)
        let full = through(ColourPass.filters(for: options(OptionChanges(filter: "invert")), table: table), red: 0.2, green: 0.6, blue: 1)
        #expect(abs(full.0 - 0.8) < 0.01 && abs(full.1 - 0.4) < 0.01 && abs(full.2 - 0) < 0.01, "\(full)")
        let half = through(ColourPass.filters(for: options(OptionChanges(filter: "invert", filterStrength: 50)), table: table), red: 0.2, green: 0.6, blue: 1)
        #expect(abs(half.0 - 0.5) < 0.01 && abs(half.1 - 0.5) < 0.01 && abs(half.2 - 0.5) < 0.01, "\(half)")
    }

    nonisolated static let realAssets = TestBinaries.repository.appendingPathComponent("content/real/library/base/assets", isDirectory: true)

    /// The real colour tables of the base files (git-ignored, read where they are): every one is
    /// a 32×32×32 volume, `neutral` changes nothing, and the others change colours.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: realAssets.appendingPathComponent("materials/lut").path),
                   "content/real/library is not on this Mac"))
    func theRealTablesAreVolumesOf32() throws {
        let names = ColourTable.names(assets: Self.realAssets)
        #expect(names.count == 28 && names.contains("neutral") && names.contains("lutx32_daisy"), "\(names)")
        for name in names {
            let table = try ColourTable.load(assets: Self.realAssets, name: name)
            #expect(table.size == 32 && table.cube.count == 32 * 32 * 32 * 4, "\(name)")
        }
        let neutral = try ColourTable.load(assets: Self.realAssets, name: "neutral")
        let kept = through(ColourPass.filters(for: options(OptionChanges(filter: "neutral")), table: neutral), red: 0.3, green: 0.55, blue: 0.8)
        #expect(abs(kept.0 - 0.3) < 0.02 && abs(kept.1 - 0.55) < 0.02 && abs(kept.2 - 0.8) < 0.02, "neutral: \(kept)")
        let daisy = try ColourTable.load(assets: Self.realAssets, name: "lutx32_daisy")
        let tinted = through(ColourPass.filters(for: options(OptionChanges(filter: "lutx32_daisy")), table: daisy), red: 0.3, green: 0.55, blue: 0.8)
        let moved: Double = abs(tinted.0 - 0.3) + abs(tinted.1 - 0.55) + abs(tinted.2 - 0.8)
        #expect(moved > 0.03, "daisy changes the colour: \(tinted)")
        #expect(throws: ColourTable.Unreadable.self) { try ColourTable.load(assets: Self.realAssets, name: "no_such_table") }
        #expect(throws: ColourTable.Unreadable.self) { try ColourTable.load(assets: Self.realAssets, name: "../lut/neutral") }
    }

    /// The web renderer: colour settings are filters, the defaults none, no image filter.
    @Test func theWebRendererHandsTheWindowItsColourFilters() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dg-colour-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "<html><body style='background:#c86432'></body></html>".write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        var configuration = WebRenderer.Configuration(folder: folder, entry: folder.appendingPathComponent("index.html"), identity: WebItemIdentity.derive(folder: folder, libraryItems: nil, runtimeDirectory: folder),
                                                      rulesDirectory: folder.appendingPathComponent("rules"))
        configuration.options = options(OptionChanges())
        let renderer = WebRenderer(configuration: configuration)
        defer { renderer.teardown() }
        #expect(renderer.contentFilters.isEmpty)
        let support = renderer.optionSupport
        #expect(support.color == OptionReach.live)
        #expect(support.hue == OptionReach.live)
        #expect(support.filter == OptionReach.none)
        #expect(support.parallax == OptionReach.none)
        var told = 0
        renderer.setContentFiltersHandler { told += 1 }
        _ = try await renderer.setOptions(options(OptionChanges(color: true, saturation: 0)), changed: ["color", "saturation"])
        #expect(renderer.contentFilters.count == 1 && told == 1)
        _ = try await renderer.setOptions(options(OptionChanges(color: true)), changed: ["saturation"])
        #expect(renderer.contentFilters.isEmpty && told == 2, "back to 50: nothing")
    }
}
