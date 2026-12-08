// Experiment E3 helper: asks the window server to composite ONLY the named windows of one display
// and writes the picture to a file. It is used to look at the wallpaper stack (system wallpaper,
// agent window, Finder desktop icons, widgets) without capturing the owner's application windows.
//
// Needs Screen Recording permission for the calling terminal. Not part of the package build.
//
//   tools/with-build-lock.sh swiftc -O Experiments/stack-capture.swift -o <scratch>/stack-capture
//   <scratch>/stack-capture <out.png> <width> <height> <windowID> [<windowID> ...]
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 5, let width = Int(arguments[2]), let height = Int(arguments[3]) else {
    FileHandle.standardError.write(Data("usage: stack-capture <out.png> <width> <height> <windowID>...\n".utf8))
    exit(64)
}
let output = URL(fileURLWithPath: arguments[1])
let wanted = arguments.dropFirst(4).compactMap { UInt32($0) }

do {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let display = content.displays.first else {
        FileHandle.standardError.write(Data("no display\n".utf8))
        exit(1)
    }
    let windows = content.windows.filter { wanted.contains($0.windowID) }
    for window in windows.sorted(by: { $0.windowLayer > $1.windowLayer }) {
        print("including window \(window.windowID) layer \(window.windowLayer) onScreen \(window.isOnScreen) owner \(window.owningApplication?.applicationName ?? "?") title \(window.title ?? "")")
    }
    let missing = wanted.filter { id in !windows.contains { $0.windowID == id } }
    if !missing.isEmpty { print("not offered by ScreenCaptureKit: \(missing)") }

    // A filter that lists several windows directly fails on macOS 26.5.2 with SCStreamError -3811,
    // even for windows that are on screen. Naming their applications and excepting every other
    // window of those applications is accepted.
    let filter: SCContentFilter
    if windows.count == 1 || ProcessInfo.processInfo.environment["STACK_FILTER"] == "windows" {
        filter = SCContentFilter(display: display, including: windows)
    } else {
        var applications: [SCRunningApplication] = []
        for window in windows {
            if let application = window.owningApplication,
               !applications.contains(where: { $0.processID == application.processID }) {
                applications.append(application)
            }
        }
        let processes = Set(applications.map(\.processID))
        let others = content.windows.filter { window in
            guard let owner = window.owningApplication else { return false }
            return processes.contains(owner.processID) && !wanted.contains(window.windowID)
        }
        print("filter: \(applications.count) applications, excepting \(others.count) of their other windows")
        filter = SCContentFilter(display: display, including: applications, exceptingWindows: others)
    }
    let configuration = SCStreamConfiguration()
    configuration.width = width
    configuration.height = height
    configuration.showsCursor = false
    let image: CGImage = try await withCheckedThrowingContinuation { continuation in
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
            if let image {
                continuation.resume(returning: image)
            } else {
                continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
            }
        }
    }
    guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        FileHandle.standardError.write(Data("cannot create \(output.path)\n".utf8))
        exit(1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        FileHandle.standardError.write(Data("cannot write \(output.path)\n".utf8))
        exit(1)
    }
    print("wrote \(output.path) \(image.width)x\(image.height)")
} catch {
    FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
    exit(1)
}
