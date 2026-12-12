// Draws the application icon with CoreGraphics. One own, simple design: a piece of sea glass (a
// rounded, frosted, tilted quadrilateral) on a deep blue-to-teal field. It deliberately resembles
// neither the Wallpaper Engine mark nor the Steam mark: the program is seen as «Wallpaper Engine»
// on this Mac (increment 11), with its own icon and its own artwork.
//
//   app-artwork iconset <folder.iconset>    the PNG files iconutil turns into an icns
//   app-artwork iconset-from-pe <exe> <folder.iconset>
//                                           the same files from the icon of a Windows program
//                                           (1.1.0 contract, rule 2: the owner's build takes the
//                                           icon of his own installed Wallpaper Engine at build
//                                           time; it is never committed). Exit 0 written, 2 no
//                                           usable icon in the file, 3 not a PE file, 4 the file
//                                           cannot be read (or is over 64 MB). Nothing is written
//                                           outside the iconset folder, and nothing on failure.
//
// The pictures for a non-Steam shortcut (cover, wide cover, hero, logo, icon) that this tool drew
// until 0.10.0 are gone: since 2026-12-02 the owner's purchased row of Wallpaper Engine opens the
// program and carries Valve's own art (amendment to the increment 11 contract, "tools and bundle").
//
// Compiled and run by tools/build-app.sh (through the build lock). Not part of any package.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}

func makeContext(width: Int, height: Int) -> CGContext {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.setAllowsAntialiasing(true)
    return context
}

func writePNG(_ context: CGContext, to url: URL) {
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        FileHandle.standardError.write(Data("cannot write \(url.path)\n".utf8))
        exit(1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        FileHandle.standardError.write(Data("cannot write \(url.path)\n".utf8))
        exit(1)
    }
    print("wrote \(url.lastPathComponent) \(image.width)x\(image.height)")
}

/// The field behind everything: a diagonal gradient from deep indigo to teal.
func fillField(_ context: CGContext, in rect: CGRect) {
    let gradient = CGGradient(colorsSpace: colorSpace,
                              colors: [color(0.06, 0.10, 0.28), color(0.05, 0.27, 0.45), color(0.04, 0.50, 0.55)] as CFArray,
                              locations: [0, 0.55, 1])!
    context.saveGState()
    context.clip(to: rect)
    context.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

/// A closed path through the points with rounded corners.
func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let count = points.count
    let start = CGPoint(x: (points[count - 1].x + points[0].x) / 2, y: (points[count - 1].y + points[0].y) / 2)
    path.move(to: start)
    for index in 0..<count {
        path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % count], radius: radius)
    }
    path.closeSubpath()
    return path
}

/// The piece of sea glass, drawn into a square of side `side` whose lower left corner is `origin`.
/// `detail` false leaves the fine highlight out (small icon sizes).
func drawGlass(_ context: CGContext, origin: CGPoint, side: CGFloat, detail: Bool = true, shadow: Bool = true) {
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * side, y: origin.y + y * side) }
    let shape = roundedPolygon([point(0.24, 0.33), point(0.66, 0.20), point(0.80, 0.60), point(0.40, 0.80)], radius: 0.11 * side)

    context.saveGState()
    if shadow {
        context.setShadow(offset: CGSize(width: 0, height: -0.025 * side), blur: 0.06 * side, color: color(0, 0.03, 0.10, 0.45))
    }
    context.addPath(shape)
    context.setFillColor(color(0.55, 0.90, 0.86, 0.96))
    context.fillPath()
    context.restoreGState()

    // The body of the glass: pale aqua at the top, deeper towards the bottom.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let body = CGGradient(colorsSpace: colorSpace,
                          colors: [color(0.86, 0.99, 0.95, 0.97), color(0.50, 0.88, 0.84, 0.95), color(0.22, 0.68, 0.72, 0.95)] as CFArray,
                          locations: [0, 0.5, 1])!
    context.drawLinearGradient(body, start: point(0.36, 0.82), end: point(0.70, 0.20), options: [])
    if detail {
        // A soft band of light across the upper left, as on a frosted surface.
        context.setLineCap(.round)
        context.setLineWidth(0.05 * side)
        context.setStrokeColor(color(1, 1, 1, 0.40))
        context.move(to: point(0.36, 0.52))
        context.addQuadCurve(to: point(0.47, 0.70), control: point(0.37, 0.64))
        context.strokePath()
    }
    context.restoreGState()

    context.addPath(shape)
    context.setStrokeColor(color(1, 1, 1, 0.55))
    context.setLineWidth(max(0.012 * side, 0.6))
    context.strokePath()
}

/// The application icon at one pixel size: a rounded tile in the proportions of macOS icons.
func drawIcon(pixels: Int) -> CGContext {
    let context = makeContext(width: pixels, height: pixels)
    let size = CGFloat(pixels)
    let inset = size * 0.098
    let tile = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let radius = tile.width * 0.2237
    let outline = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.03, color: color(0, 0, 0, 0.35))
    context.addPath(outline)
    context.setFillColor(color(0.05, 0.25, 0.42))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(outline)
    context.clip()
    fillField(context, in: tile)
    // A faint line of light along the top edge of the tile.
    let sheen = CGGradient(colorsSpace: colorSpace, colors: [color(1, 1, 1, 0.16), color(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(sheen, start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.midY), options: [])
    context.restoreGState()

    drawGlass(context, origin: tile.origin, side: tile.width, detail: pixels >= 64, shadow: pixels >= 32)
    return context
}

// MARK: - The icon of a Windows program (iconset-from-pe)

/// Why no icon came out of a file: the exit status of the command.
struct PEIconFailure: Error {
    let status: Int32
    let reason: String
}

/// The largest picture of the program's icon (RT_GROUP_ICON 14, its member in RT_ICON 3), read
/// from the resource section of a PE file (PE32 or PE32+). Group 102 when the file has it (the
/// launcher of Wallpaper Engine 2.8), otherwise the first group; the first language of each entry.
/// Written anew from the PE/COFF specification; the probe of the UI research
/// (content/reports/v110-ui/pe_icon_probe.py) read the same structures.
func largestIconPicture(in data: Data) throws -> (bytes: Data, width: Int, height: Int, bitCount: Int) {
    let bytes = [UInt8](data)
    func u16(_ at: Int) throws -> Int {
        guard at >= 0, at + 2 <= bytes.count else { throw PEIconFailure(status: 3, reason: "a field lies outside the file (offset \(at))") }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8
    }
    func u32(_ at: Int) throws -> Int {
        guard at >= 0, at + 4 <= bytes.count else { throw PEIconFailure(status: 3, reason: "a field lies outside the file (offset \(at))") }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24
    }
    guard bytes.count >= 0x40, bytes[0] == 0x4D, bytes[1] == 0x5A else { throw PEIconFailure(status: 3, reason: "no MZ header") }
    let pe = try u32(0x3C)
    guard pe + 24 <= bytes.count, bytes[pe] == 0x50, bytes[pe + 1] == 0x45, bytes[pe + 2] == 0, bytes[pe + 3] == 0 else {
        throw PEIconFailure(status: 3, reason: "no PE signature")
    }
    let sectionCount = try u16(pe + 6)
    let optionalSize = try u16(pe + 20)
    let optional = pe + 24
    let magic = try u16(optional)
    guard magic == 0x10B || magic == 0x20B else { throw PEIconFailure(status: 3, reason: String(format: "optional header magic 0x%X", magic)) }
    let directories = optional + (magic == 0x10B ? 96 : 112)
    let directoryCount = try u32(optional + (magic == 0x10B ? 92 : 108))
    guard directoryCount > 2 else { throw PEIconFailure(status: 2, reason: "no resource directory") }
    let resourceRVA = try u32(directories + 16)
    guard resourceRVA != 0 else { throw PEIconFailure(status: 2, reason: "no resource section") }
    var sections: [(address: Int, size: Int, raw: Int)] = []
    for index in 0..<sectionCount {
        let entry = optional + optionalSize + 40 * index
        sections.append((try u32(entry + 12), max(try u32(entry + 8), try u32(entry + 16)), try u32(entry + 20)))
    }
    func offset(_ rva: Int) throws -> Int {
        for section in sections where rva >= section.address && rva < section.address + section.size {
            return rva - section.address + section.raw
        }
        throw PEIconFailure(status: 3, reason: String(format: "address 0x%X lies in no section", rva))
    }
    let base = try offset(resourceRVA)
    // One level of the resource tree: (name or id, offset of the entry's target).
    func directory(_ at: Int) throws -> [(id: Int?, target: Int)] {
        let named = try u16(at + 12), ids = try u16(at + 14)
        guard named + ids <= 4096 else { throw PEIconFailure(status: 3, reason: "a resource directory of \(named + ids) entries") }
        return try (0..<(named + ids)).map { index in
            let name = try u32(at + 16 + 8 * index)
            return ((name & 0x8000_0000) != 0 ? nil : name, try u32(at + 20 + 8 * index))
        }
    }
    var visited = 0
    // Follows subdirectories (first language) down to the data entry, and returns its bytes.
    func leaf(_ target: Int) throws -> Data {
        var target = target
        while (target & 0x8000_0000) != 0 {
            visited += 1
            guard visited < 10_000, let first = try directory(base + (target & 0x7FFF_FFFF)).first else {
                throw PEIconFailure(status: 3, reason: "an empty or looping resource directory")
            }
            target = first.target
        }
        let rva = try u32(base + target), size = try u32(base + target + 4)
        let start = try offset(rva)
        guard size > 0, start + size <= bytes.count else { throw PEIconFailure(status: 3, reason: "a resource outside the file") }
        return data.subdata(in: data.startIndex + start ..< data.startIndex + start + size)
    }
    let types = try directory(base)
    guard let groupType = types.first(where: { $0.id == 14 && ($0.target & 0x8000_0000) != 0 }),
          let iconType = types.first(where: { $0.id == 3 && ($0.target & 0x8000_0000) != 0 }) else {
        throw PEIconFailure(status: 2, reason: "no icon group or no icon in the resources")
    }
    let groups = try directory(base + (groupType.target & 0x7FFF_FFFF))
    guard let group = groups.first(where: { $0.id == 102 }) ?? groups.first else { throw PEIconFailure(status: 2, reason: "no icon group") }
    let header = try leaf(group.target)
    let headerBytes = [UInt8](header)
    guard headerBytes.count >= 6 else { throw PEIconFailure(status: 2, reason: "a short icon group") }
    let count = Int(headerBytes[4]) | Int(headerBytes[5]) << 8
    var best: (width: Int, height: Int, bitCount: Int, id: Int)?
    for index in 0..<count {
        let at = 6 + 14 * index
        guard at + 14 <= headerBytes.count else { break }
        let width = headerBytes[at] == 0 ? 256 : Int(headerBytes[at])
        let height = headerBytes[at + 1] == 0 ? 256 : Int(headerBytes[at + 1])
        let bitCount = Int(headerBytes[at + 6]) | Int(headerBytes[at + 7]) << 8
        let id = Int(headerBytes[at + 12]) | Int(headerBytes[at + 13]) << 8
        if let chosen = best, (chosen.width * chosen.height, chosen.bitCount) >= (width * height, bitCount) { continue }
        best = (width, height, bitCount, id)
    }
    guard let chosen = best else { throw PEIconFailure(status: 2, reason: "an icon group without members") }
    let icons = try directory(base + (iconType.target & 0x7FFF_FFFF))
    guard let icon = icons.first(where: { $0.id == chosen.id }) else { throw PEIconFailure(status: 2, reason: "icon \(chosen.id) of the group is missing") }
    return (try leaf(icon.target), chosen.width, chosen.height, chosen.bitCount)
}

/// A PNG member as it is, or a 32 bpp DIB (BITMAPINFOHEADER, twice the height for the AND mask,
/// bottom-up BGRA) as an image. Anything else is no usable icon.
func iconImage(_ picture: Data) throws -> CGImage {
    if picture.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PEIconFailure(status: 2, reason: "the PNG of the icon does not decode")
        }
        return image
    }
    let bytes = [UInt8](picture)
    func i32(_ at: Int) -> Int { Int(Int32(bitPattern: UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24)) }
    guard bytes.count >= 40 else { throw PEIconFailure(status: 2, reason: "a short bitmap") }
    let headerSize = i32(0), width = i32(4), height = i32(8) / 2
    let bitCount = Int(bytes[14]) | Int(bytes[15]) << 8
    guard headerSize >= 40, bitCount == 32, width > 0, height > 0, width <= 1024, height <= 1024,
          headerSize + width * height * 4 <= bytes.count else {
        throw PEIconFailure(status: 2, reason: "the bitmap is not a 32 bpp BITMAPINFOHEADER (\(bitCount) bpp)")
    }
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    for row in 0..<height {
        let from = headerSize + (height - 1 - row) * width * 4
        for column in 0..<width {
            let source = from + column * 4, target = (row * width + column) * 4
            let alpha = Int(bytes[source + 3])
            // Premultiplied, as the context below expects.
            rgba[target] = UInt8(Int(bytes[source + 2]) * alpha / 255)
            rgba[target + 1] = UInt8(Int(bytes[source + 1]) * alpha / 255)
            rgba[target + 2] = UInt8(Int(bytes[source]) * alpha / 255)
            rgba[target + 3] = UInt8(alpha)
        }
    }
    guard let provider = CGDataProvider(data: Data(rgba) as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: colorSpace,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                              decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
        throw PEIconFailure(status: 2, reason: "the bitmap cannot be made into an image")
    }
    return image
}

/// The most common fully opaque colour of the picture (the colour of the plate behind it).
func commonOpaqueColour(_ image: CGImage) -> CGColor? {
    let width = image.width, height = image.height
    let context = makeContext(width: width, height: height)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    let stride = context.bytesPerRow
    var counts: [UInt32: Int] = [:]
    for row in 0..<height {
        for column in 0..<width {
            let at = row * stride + column * 4
            guard pixels[at + 3] == 255 else { continue }
            counts[UInt32(pixels[at]) << 16 | UInt32(pixels[at + 1]) << 8 | UInt32(pixels[at + 2]), default: 0] += 1
        }
    }
    guard let top = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return nil }
    return color(CGFloat(top >> 16 & 0xFF) / 255, CGFloat(top >> 8 & 0xFF) / 255, CGFloat(top & 0xFF) / 255)
}

/// The icon of macOS proportions from the Windows icon: on a transparent 1024 canvas a rounded
/// plate (inset 100, side 824, corner 0.2237 of the side) filled with the picture's most common
/// opaque colour, and the picture scaled into the plate. A round mark thus becomes a full rounded
/// square of its own colour.
func composedIcon(_ source: CGImage) throws -> CGImage {
    guard source.width == source.height, source.width >= 128 else {
        throw PEIconFailure(status: 2, reason: "the icon is \(source.width)x\(source.height), not square and at least 128")
    }
    guard let plateColour = commonOpaqueColour(source) else { throw PEIconFailure(status: 2, reason: "the icon has no opaque pixel") }
    let context = makeContext(width: 1024, height: 1024)
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let radius = plate.width * 0.2237
    context.addPath(CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    context.setFillColor(plateColour)
    context.fill(plate)
    context.draw(source, in: plate)
    guard let image = context.makeImage() else { throw PEIconFailure(status: 2, reason: "the icon cannot be drawn") }
    return image
}

let iconsetEntries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32), ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256), ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
let usage = "usage: app-artwork iconset <folder.iconset> | app-artwork iconset-from-pe <exe> <folder.iconset>\n"

let arguments = CommandLine.arguments
switch (arguments.count, arguments.count > 1 ? arguments[1] : "") {
case (3, "iconset"):
    let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // The names and sizes iconutil expects.
    for (name, pixels) in iconsetEntries {
        writePNG(drawIcon(pixels: pixels), to: folder.appendingPathComponent(name))
    }

case (4, "iconset-from-pe"):
    let file = URL(fileURLWithPath: arguments[2])
    let folder = URL(fileURLWithPath: arguments[3], isDirectory: true)
    do {
        // Read-only, a regular file, at most 64 MB.
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        guard let attributes, attributes[.type] as? FileAttributeType == .typeRegular else {
            throw PEIconFailure(status: 4, reason: "not a readable regular file")
        }
        guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 64 << 20 else { throw PEIconFailure(status: 4, reason: "larger than 64 MB") }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw PEIconFailure(status: 4, reason: "cannot be read") }
        let picture = try largestIconPicture(in: data)
        let source = try iconImage(picture.bytes)
        let icon = try composedIcon(source)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, pixels) in iconsetEntries {
            let context = makeContext(width: pixels, height: pixels)
            context.draw(icon, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            writePNG(context, to: folder.appendingPathComponent(name))
        }
        print("icon from \(file.lastPathComponent): \(picture.width)x\(picture.height), \(picture.bitCount) bpp, \(picture.bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "PNG" : "bitmap") of \(picture.bytes.count) bytes, on a plate of its most common colour")
    } catch let failure as PEIconFailure {
        FileHandle.standardError.write(Data("app-artwork: no icon taken from \(file.lastPathComponent): \(failure.reason)\n".utf8))
        exit(failure.status)
    } catch {
        FileHandle.standardError.write(Data("app-artwork: no icon taken from \(file.lastPathComponent): \(error)\n".utf8))
        exit(4)
    }

default:
    FileHandle.standardError.write(Data(usage.utf8))
    exit(64)
}
