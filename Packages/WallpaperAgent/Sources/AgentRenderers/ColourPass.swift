import AgentCore
import CoreImage
import Foundation
import WEKit

/// Wallpaper Engine's per-wallpaper colour settings and image filter for what the agent shows
/// itself (docs/02-architecture.md, "Agent and hosts: Wallpaper Engine's per-wallpaper options"):
/// video, web pages, and scenes on a host that does not take them. A Core Image filter on the
/// view that holds the renderer's presentation (`NSView.contentFilters`, with
/// `layerUsesCoreImageFilters` set only while there is one), with the arithmetic of Wallpaper
/// Engine's own pass, `ccsimple` (its shader in the base files, `shaders/ccsimple.frag`, read to
/// learn it; written anew here):
///
/// - contrast: `mix(0.5, rgb, (c/50)^0.5)`;
/// - then in HSV: the value times `(b/50)^2`, the saturation times `(s/50)^0.5`, the hue plus
///   `h/100 − 0.5` of a turn;
/// - then the colour table (a 3D lookup), mixed with the picture by `filterStrength/100`.
///
/// The whole pass is one colour cube (`CIColorCubeWithColorSpace` in sRGB, so it works on the
/// values as the frame holds them, as the shader does): every step is a function of the colour
/// alone, so it is computed here for a grid of 33×33×33 colours (the table's own grid when only
/// the table is in force) and the window's renderer looks it up per pixel. A kernel of its own
/// cannot be used: the window server, which draws a layer's filters, runs only Core Image's own
/// filters and ignores a filter class of the application (measured, NOTES.md).
///
/// With every option at its default no filter is made at all: `filters(for:table:)` is empty and
/// the view renders as it did before.
public enum ColourPass {
    /// The grid of the cube when the colour settings are in force.
    public static let gridSize = 33

    /// The four numbers of `ccsimple`'s `g_Params`: value factor, contrast, saturation factor,
    /// hue shift in turns.
    public static func parameters(_ options: PlaybackOptions) -> (brightness: Double, contrast: Double, saturation: Double, hue: Double) {
        (pow(options.brightness / 50, 2), (options.contrast / 50).squareRoot(), (options.saturation / 50).squareRoot(),
         options.hue / 100 - 0.5)
    }

    /// The filters for these options; empty when the options change nothing. `table` is the
    /// colour table of `options.filter`, when it could be read (and the renderer offers the
    /// filter at all).
    public static func filters(for options: PlaybackOptions, table: ColourTable?) -> [CIFilter] {
        let colour = options.colourAdjusted
        let usedTable = options.filterActive ? table : nil
        guard colour || usedTable != nil else { return [] }
        let strength = Float(min(1, max(0, options.filterStrength / 100)))
        let size = colour ? gridSize : usedTable!.size
        let last = Double(size - 1)
        let values = parameters(options)
        var data = [Float](repeating: 1, count: size * size * size * 4)
        for blue in 0..<size {
            for green in 0..<size {
                for red in 0..<size {
                    var rgb = (Double(red) / last, Double(green) / last, Double(blue) / last)
                    if colour { rgb = apply(values, rgb.0, rgb.1, rgb.2) }
                    var out = (Float(min(1, max(0, rgb.0))), Float(min(1, max(0, rgb.1))), Float(min(1, max(0, rgb.2))))
                    if let usedTable {
                        let looked = usedTable.lookup(out.0, out.1, out.2)
                        out = (out.0 + (looked.0 - out.0) * strength, out.1 + (looked.1 - out.1) * strength, out.2 + (looked.2 - out.2) * strength)
                    }
                    let index = ((blue * size + green) * size + red) * 4
                    data[index] = out.0
                    data[index + 1] = out.1
                    data[index + 2] = out.2
                }
            }
        }
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return [] }
        filter.setValue(size, forKey: "inputCubeDimension")
        filter.setValue(data.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
        filter.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        return [filter]
    }

    /// One colour through `ccsimple`'s colour step, on sRGB-encoded values 0…1 (the result may
    /// lie above 1 where the brightness lifts it; the screen clamps it).
    public static func apply(_ options: PlaybackOptions, red: Double, green: Double, blue: Double) -> (Double, Double, Double) {
        guard options.colourAdjusted else { return (red, green, blue) }
        return apply(parameters(options), red, green, blue)
    }

    static func apply(_ values: (brightness: Double, contrast: Double, saturation: Double, hue: Double),
                      _ red: Double, _ green: Double, _ blue: Double) -> (Double, Double, Double) {
        let r = 0.5 + (red - 0.5) * values.contrast, g = 0.5 + (green - 0.5) * values.contrast, b = 0.5 + (blue - 0.5) * values.contrast
        // rgb → hsv
        let maximum = max(r, g, b), minimum = min(r, g, b), delta = maximum - minimum
        var hue = 0.0
        if delta > 0 {
            if maximum == r {
                hue = (g - b) / delta / 6
            } else if maximum == g {
                hue = ((b - r) / delta + 2) / 6
            } else {
                hue = ((r - g) / delta + 4) / 6
            }
        }
        let saturation = (maximum > 0 ? delta / maximum : 0) * values.saturation
        let value = maximum * values.brightness
        hue += values.hue
        // hsv → rgb, as the shader does it: abs(fract(h + k) * 6 − 3) − 1, clamped, per channel.
        func channel(_ offset: Double) -> Double {
            let shifted = hue + offset
            let ramp = min(max(abs((shifted - shifted.rounded(.down)) * 6 - 3) - 1, 0), 1)
            return value * (1 + (ramp - 1) * saturation)
        }
        return (channel(1), channel(2.0 / 3), channel(1.0 / 3))
    }
}

/// A colour table of the base files (`assets/materials/lut/<name>.tex`): a volume texture of
/// N×N×N colours. WEKit decodes the real ones (32×32×32, RGBA8888, an embedded PNG, flags
/// `clampUVs, volume`) to an image N wide and N×N high in which x is red, y mod N green and
/// y div N blue: the order Core Image's colour cube wants (red fastest, then green, then blue).
public struct ColourTable: Sendable, Equatable {
    public let name: String
    public let size: Int
    /// size³ colours, RGBA, 0…1, red fastest.
    public let cube: [Float]

    public struct Unreadable: Error, CustomStringConvertible {
        public let description: String
    }

    /// The folder of the tables in an assets folder.
    public static func folder(assets: URL) -> URL {
        assets.appendingPathComponent("materials/lut", isDirectory: true)
    }

    /// The names of the tables (the stems of the `.tex` files directly in the folder), sorted.
    public static func names(assets: URL) -> [String] {
        let folder = folder(assets: assets)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { $0.lowercased().hasSuffix(".tex") }.map { String($0.dropLast(4)) }
            .filter(PlaybackOptions.isValidFilterName).sorted { $0.lowercased() < $1.lowercased() }
    }

    /// Reads one table. Throws `Unreadable` with the reason for a name that is not one, a file
    /// that is missing or is not a volume of N×N×N colours.
    public static func load(assets: URL, name: String) throws -> ColourTable {
        guard !name.isEmpty, PlaybackOptions.isValidFilterName(name) else { throw Unreadable(description: "\"\(name)\" is not the name of a colour table") }
        let url = folder(assets: assets).appendingPathComponent(name + ".tex")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Unreadable(description: "the colour table \(name) is not in \(folder(assets: assets).path)")
        }
        let image: RGBAImage
        do {
            image = try TEXImage(url: url).decodeRGBA()
        } catch {
            throw Unreadable(description: "the colour table \(name) cannot be read: \(error)")
        }
        let size = image.width
        guard size >= 2, size <= 64, image.height == size * size else {
            throw Unreadable(description: "the colour table \(name) is \(image.width)x\(image.height), not a volume of N×N×N colours")
        }
        let bytes = [UInt8](image.pixels)
        guard bytes.count >= size * size * size * 4 else { throw Unreadable(description: "the colour table \(name) is short") }
        var cube = [Float](repeating: 0, count: size * size * size * 4)
        for index in 0..<(size * size * size) {
            cube[index * 4] = Float(bytes[index * 4]) / 255
            cube[index * 4 + 1] = Float(bytes[index * 4 + 1]) / 255
            cube[index * 4 + 2] = Float(bytes[index * 4 + 2]) / 255
            cube[index * 4 + 3] = 1
        }
        return ColourTable(name: name, size: size, cube: cube)
    }

    /// The colour the table gives for an sRGB colour 0…1: trilinear between its grid points,
    /// as a 3D texture lookup does.
    func lookup(_ red: Float, _ green: Float, _ blue: Float) -> (Float, Float, Float) {
        let last = Float(size - 1)
        func split(_ value: Float) -> (Int, Int, Float) {
            let position = min(max(value, 0), 1) * last
            let low = min(Int(position), size - 1)
            return (low, min(low + 1, size - 1), position - Float(low))
        }
        let (r0, r1, rf) = split(red), (g0, g1, gf) = split(green), (b0, b1, bf) = split(blue)
        func at(_ r: Int, _ g: Int, _ b: Int, _ channel: Int) -> Float { cube[((b * size + g) * size + r) * 4 + channel] }
        func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        var out: [Float] = [0, 0, 0]
        for channel in 0..<3 {
            let c00 = mix(at(r0, g0, b0, channel), at(r1, g0, b0, channel), rf)
            let c10 = mix(at(r0, g1, b0, channel), at(r1, g1, b0, channel), rf)
            let c01 = mix(at(r0, g0, b1, channel), at(r1, g0, b1, channel), rf)
            let c11 = mix(at(r0, g1, b1, channel), at(r1, g1, b1, channel), rf)
            out[channel] = mix(mix(c00, c10, gf), mix(c01, c11, gf), bf)
        }
        return (out[0], out[1], out[2])
    }
}
