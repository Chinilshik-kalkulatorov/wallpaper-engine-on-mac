// Draws the application icon with CoreGraphics. One own, simple design: a piece of sea glass (a
// rounded, frosted, tilted quadrilateral) on a deep blue-to-teal field. It deliberately resembles
// neither the Wallpaper Engine mark nor the Steam mark: the program is seen as «Wallpaper Engine»
// on this Mac (increment 11), with its own icon and its own artwork.
//
//   app-artwork iconset <folder.iconset>    the PNG files iconutil turns into an icns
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

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: app-artwork iconset <folder.iconset>\n".utf8))
    exit(64)
}
let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

switch arguments[1] {
case "iconset":
    // The names and sizes iconutil expects.
    let entries: [(String, Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32), ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256), ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ]
    for (name, pixels) in entries {
        writePNG(drawIcon(pixels: pixels), to: folder.appendingPathComponent(name))
    }

default:
    FileHandle.standardError.write(Data("usage: app-artwork iconset <folder.iconset>\n".utf8))
    exit(64)
}
