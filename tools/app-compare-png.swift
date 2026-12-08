// Compares two pictures pixel by pixel. Used by tools/build-app.sh to show that the scene host
// inside the bundle draws what the host as it was built draws.
//
//   app-compare-png <first.png> <second.png> [<tolerance>]
//
// Prints the size, how many pixels differ and the largest difference per channel (0 to 255).
// Exit status 0 when the sizes are equal, no channel differs by more than the tolerance (default
// 0) and the first picture is not one flat colour (a blank picture proves nothing); 1 otherwise;
// 64 for wrong arguments.
import CoreGraphics
import Foundation
import ImageIO

func pixels(_ path: String) -> (width: Int, height: Int, bytes: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
        guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return drawn ? (width, height, bytes) : nil
}

let arguments = CommandLine.arguments
guard arguments.count == 3 || arguments.count == 4, let tolerance = arguments.count == 4 ? Int(arguments[3]) : 0 else {
    FileHandle.standardError.write(Data("usage: app-compare-png <first.png> <second.png> [<tolerance>]\n".utf8))
    exit(64)
}
guard let first = pixels(arguments[1]), let second = pixels(arguments[2]) else {
    print("compare: one of the pictures cannot be read")
    exit(1)
}
let name = URL(fileURLWithPath: arguments[1]).lastPathComponent + " / " + URL(fileURLWithPath: arguments[2]).lastPathComponent
guard first.width == second.width, first.height == second.height else {
    print("compare \(name): sizes differ, \(first.width)x\(first.height) and \(second.width)x\(second.height)")
    exit(1)
}
var largest = [0, 0, 0, 0]
var differing = 0
var colours = Set<UInt32>()
for index in stride(from: 0, to: first.bytes.count, by: 4) {
    var differs = false
    for channel in 0..<4 {
        let difference = abs(Int(first.bytes[index + channel]) - Int(second.bytes[index + channel]))
        if difference > 0 { differs = true }
        if difference > largest[channel] { largest[channel] = difference }
    }
    if differs { differing += 1 }
    if colours.count < 16 {
        colours.insert(UInt32(first.bytes[index]) << 16 | UInt32(first.bytes[index + 1]) << 8 | UInt32(first.bytes[index + 2]))
    }
}
let total = first.width * first.height
let verdict = largest.max() ?? 0 <= tolerance
print("compare \(name): \(first.width)x\(first.height), \(differing) of \(total) pixels differ, largest difference red \(largest[0]) green \(largest[1]) blue \(largest[2]) alpha \(largest[3]) (allowed \(tolerance)), \(colours.count >= 16 ? "16 or more" : String(colours.count)) colours: \(verdict && colours.count > 1 ? "SAME" : "DIFFERENT")")
if colours.count <= 1 {
    print("compare \(name): the first picture is one flat colour; that proves nothing")
    exit(1)
}
exit(verdict ? 0 : 1)
