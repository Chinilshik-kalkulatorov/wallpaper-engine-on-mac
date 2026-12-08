import Accelerate
import CoreGraphics
import CSceneHostTransport
import Foundation
import IOSurface

/// An IOSurface reference that may cross threads. IOSurface objects are safe to use from any
/// thread; the type only lacks the annotation.
public struct SurfaceHandle: @unchecked Sendable {
    public let surface: IOSurfaceRef
    public init(_ surface: IOSurfaceRef) { self.surface = surface }
    public var width: Int { IOSurfaceGetWidth(surface) }
    public var height: Int { IOSurfaceGetHeight(surface) }
    public var id: UInt32 { IOSurfaceGetID(surface) }
}

/// One pixel as the eye sees it: red, green, blue, alpha.
public struct PixelRGBA: Sendable, Equatable, CustomStringConvertible {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var description: String { "(\(red), \(green), \(blue), \(alpha))" }

    /// True when every colour channel is within `tolerance` of `other`.
    public func isClose(to other: PixelRGBA, tolerance: Int = 1) -> Bool {
        abs(Int(red) - Int(other.red)) <= tolerance && abs(Int(green) - Int(other.green)) <= tolerance
            && abs(Int(blue) - Int(other.blue)) <= tolerance
    }
}

/// The lowest and the highest value of each colour channel over the pixels of a frame
/// (`SceneSurface.colourRange`). The alpha channel is not looked at.
public struct ColourRange: Sendable, Equatable {
    /// The lowest red, green and blue found (alpha is 255 here and means nothing).
    public var lowest: PixelRGBA
    /// The highest red, green and blue found.
    public var highest: PixelRGBA
    /// False when the reading ended early because the spread went beyond the limit that was
    /// given: the range then covers the rows read so far, not the whole frame.
    public var complete: Bool

    public init(lowest: PixelRGBA, highest: PixelRGBA, complete: Bool = true) {
        self.lowest = lowest
        self.highest = highest
        self.complete = complete
    }

    /// The widest distance between lowest and highest of one channel: 0 for a frame of exactly
    /// one colour.
    public var spread: Int {
        max(Int(highest.red) - Int(lowest.red), Int(highest.green) - Int(lowest.green), Int(highest.blue) - Int(lowest.blue))
    }
}

/// The frame format of protocol v1 and the surface rules both sides follow.
///
/// Format: 32-bit BGRA (bytes in memory: blue, green, red, alpha), alpha always 255, tagged sRGB,
/// row 0 is the top row of the picture, which is how `CALayer.contents` shows an IOSurface.
public enum SceneSurface {
    /// 'BGRA'
    public static let pixelFormat: UInt32 = 0x4247_5241

    /// Creates one surface of the pool. `global` adds the deprecated global-lookup flag and is
    /// used only by the `global-id` fallback transport.
    public static func make(width: Int, height: Int, global: Bool = false) -> IOSurfaceRef? {
        guard width > 0, height > 0, width <= 16_384, height <= 16_384 else { return nil }
        var properties: [String: Any] = [
            kIOSurfaceWidth as String: width,
            kIOSurfaceHeight as String: height,
            kIOSurfaceBytesPerElement as String: 4,
            kIOSurfacePixelFormat as String: pixelFormat,
        ]
        if global { properties["IOSurfaceIsGlobal"] = true }
        guard let surface = IOSurfaceCreate(properties as CFDictionary) else { return nil }
        if let space = CGColorSpace(name: CGColorSpace.sRGB), let list = space.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, list)
        }
        setFrameNumber(surface, SceneHostProtocolVersion.frameAttachmentDrawing)
        return surface
    }

    /// Why a surface received from a host cannot be used, or nil when it is fine.
    public static func problem(with surface: IOSurfaceRef, expectedWidth: Int, expectedHeight: Int) -> String? {
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        if width != expectedWidth || height != expectedHeight {
            return "surface is \(width)x\(height), announced \(expectedWidth)x\(expectedHeight)"
        }
        if IOSurfaceGetPixelFormat(surface) != pixelFormat {
            return "surface pixel format is not BGRA"
        }
        if IOSurfaceGetBytesPerElement(surface) != 4 || IOSurfaceGetBytesPerRow(surface) < width * 4 {
            return "surface row layout is not 4 bytes per pixel"
        }
        return nil
    }

    // MARK: Frame number attachment

    public static func setFrameNumber(_ surface: IOSurfaceRef, _ number: Int64) {
        IOSurfaceSetValue(surface, SceneHostProtocolVersion.frameAttachmentKey as CFString, NSNumber(value: number))
    }

    public static func frameNumber(_ surface: IOSurfaceRef) -> Int64? {
        (IOSurfaceCopyValue(surface, SceneHostProtocolVersion.frameAttachmentKey as CFString) as? NSNumber)?.int64Value
    }

    // MARK: Pixel access

    /// Reads one pixel through the CPU mapping. `y` counts from the top row.
    public static func pixel(_ surface: IOSurfaceRef, x: Int, y: Int) -> PixelRGBA? {
        guard x >= 0, y >= 0, x < IOSurfaceGetWidth(surface), y < IOSurfaceGetHeight(surface) else { return nil }
        guard IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface)
        let p = base.advanced(by: y * IOSurfaceGetBytesPerRow(surface) + x * 4).assumingMemoryBound(to: UInt8.self)
        return PixelRGBA(p[2], p[1], p[0], p[3])
    }

    /// Reads several pixels under one lock, in the order of `places` (`y` counts from the top
    /// row). Nothing is copied but the pixels asked for, and the surface is not kept. Nil when
    /// the surface is not BGRA, cannot be locked or a place is outside it.
    public static func pixels(_ surface: IOSurfaceRef, at places: [(x: Int, y: Int)]) -> [PixelRGBA]? {
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        guard IOSurfaceGetPixelFormat(surface) == pixelFormat, IOSurfaceGetBytesPerElement(surface) == 4,
              places.allSatisfy({ $0.x >= 0 && $0.y >= 0 && $0.x < width && $0.y < height }) else { return nil }
        guard IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface)
        let stride = IOSurfaceGetBytesPerRow(surface)
        return places.map { place in
            let p = base.advanced(by: place.y * stride + place.x * 4).assumingMemoryBound(to: UInt8.self)
            return PixelRGBA(p[2], p[1], p[0], p[3])
        }
    }

    /// Rows that `colourRange` counts in one go.
    static let colourRangeBand = 64

    /// The lowest and highest value of each colour channel over **every** pixel of the surface,
    /// read under one lock; nothing is copied and the surface is not kept. This is what a
    /// client uses to tell whether a frame has anything in it (the agent's picture check): a
    /// line two pixels thick or a dot of a few pixels widens the range, wherever it is.
    ///
    /// With `stopBeyond` the reading ends at the first band of rows that takes the spread of a
    /// channel beyond that limit (`complete` is false then), so a frame with a picture in it
    /// costs a fraction of a millisecond. A frame of one colour is read to its end: a row
    /// that equals the row above it byte for byte adds nothing and is only compared, so a
    /// frame of exactly one colour is one pass of `memcmp` (about 2 ms for 2560x1664); other
    /// rows are counted band by band with vImage's histogram.
    ///
    /// Nil when the surface is not BGRA with four bytes per pixel or cannot be locked.
    public static func colourRange(_ surface: IOSurfaceRef, stopBeyond limit: Int? = nil) -> ColourRange? {
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        guard width > 0, height > 0, IOSurfaceGetPixelFormat(surface) == pixelFormat, IOSurfaceGetBytesPerElement(surface) == 4,
              IOSurfaceGetBytesPerRow(surface) >= width * 4 else { return nil }
        guard IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface)
        let stride = IOSurfaceGetBytesPerRow(surface)
        let rowBytes = width * 4
        // Lowest and highest per channel in memory order: blue, green, red.
        var lowest = [255, 255, 255], highest = [0, 0, 0]
        var complete = true
        // Four histograms of 256 counts each, in memory order: blue, green, red, alpha.
        var counts = [vImagePixelCount](repeating: 0, count: 4 * 256)
        var row = 0
        while row < height {
            if row > 0, memcmp(base.advanced(by: row * stride), base.advanced(by: (row - 1) * stride), rowBytes) == 0 {
                row += 1
                continue
            }
            let rows = min(colourRangeBand, height - row)
            var buffer = vImage_Buffer(data: base.advanced(by: row * stride), height: vImagePixelCount(rows),
                                       width: vImagePixelCount(width), rowBytes: stride)
            let failed: Bool = counts.withUnsafeMutableBufferPointer { all in
                guard let start = all.baseAddress else { return true }
                var channels: [UnsafeMutablePointer<vImagePixelCount>?] = [start, start + 256, start + 512, start + 768]
                return vImageHistogramCalculation_ARGB8888(&buffer, &channels, vImage_Flags(kvImageNoFlags)) != kvImageNoError
            }
            guard !failed else { return nil }
            for channel in 0..<3 {
                let offset = channel * 256
                var low = 0
                while low < lowest[channel], counts[offset + low] == 0 { low += 1 }
                lowest[channel] = min(lowest[channel], low)
                var high = 255
                while high > highest[channel], counts[offset + high] == 0 { high -= 1 }
                highest[channel] = max(highest[channel], high)
            }
            row += rows
            if let limit, (0..<3).contains(where: { highest[$0] - lowest[$0] > limit }), row < height {
                complete = false
                break
            }
        }
        return ColourRange(lowest: PixelRGBA(UInt8(lowest[2]), UInt8(lowest[1]), UInt8(lowest[0])),
                           highest: PixelRGBA(UInt8(highest[2]), UInt8(highest[1]), UInt8(highest[0])), complete: complete)
    }

    /// Copies the whole surface as tightly packed BGRA rows, top row first.
    public static func copyBGRA(_ surface: IOSurfaceRef) -> Data? {
        guard IOSurfaceLock(surface, .readOnly, nil) == KERN_SUCCESS else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        let stride = IOSurfaceGetBytesPerRow(surface)
        let base = IOSurfaceGetBaseAddress(surface)
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { raw in
            guard let out = raw.baseAddress else { return }
            for row in 0..<height {
                memcpy(out.advanced(by: row * width * 4), base.advanced(by: row * stride), width * 4)
            }
        }
        return data
    }
}

// MARK: - Transport

public enum SurfaceTransportError: Error, CustomStringConvertible {
    case mach(operation: String, code: Int32)
    case timedOut(String)
    case lookupFailed(index: Int)
    case badSurface(String)
    case countMismatch(announced: Int, received: Int)

    public var description: String {
        switch self {
        case .mach(let operation, let code):
            return "\(operation) failed: \(String(cString: dg_error_string(code))) (\(code))"
        case .timedOut(let what): return "timed out waiting for \(what)"
        case .lookupFailed(let index): return "surface \(index) could not be looked up"
        case .badSurface(let text): return text
        case .countMismatch(let announced, let received):
            return "the host announced \(announced) surfaces and sent \(received)"
        }
    }
}

/// Client end of the Mach rendezvous: a receive right registered under a unique name in the
/// bootstrap namespace of this process. The name goes to the host on its command line.
public final class SurfaceRendezvous: @unchecked Sendable {
    public let name: String
    private let port: mach_port_t
    /// Messages that came from a process other than the expected sender and were discarded.
    /// Touched only by `receive`, which the caller runs on one queue.
    public private(set) var foreignMessages = 0

    public init() throws {
        var random = SystemRandomNumberGenerator()
        let name = String(format: "dev.driftglass.scenehost.%d.%016llx", getpid(), random.next() as UInt64)
        var port: mach_port_t = 0
        let result = dg_rendezvous_check_in(name, &port)
        guard result == KERN_SUCCESS else {
            throw SurfaceTransportError.mach(operation: "bootstrap_check_in(\(name))", code: result)
        }
        self.name = name
        self.port = port
    }

    deinit {
        dg_rendezvous_close(port)
    }

    /// Waits for the surface message of `generation` from process `sender`. Messages of an older
    /// generation, and messages from any other process, are released and skipped: another process
    /// of the user can find the name (it is on the host's command line) and send to it, and that
    /// must neither be taken for the host's pool nor end the host. The surfaces are returned in
    /// pool order.
    public func receive(generation: Int, count: Int, width: Int, height: Int, sender: Int32,
                        timeout: TimeInterval) throws -> [SurfaceHandle] {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw SurfaceTransportError.timedOut("the surface message of generation \(generation)") }
            var ports = [mach_port_t](repeating: 0, count: Int(DG_MAX_SURFACES))
            var payload = dg_surface_payload_t()
            var senderPID: Int32 = -1
            let result = dg_rendezvous_receive(port, UInt32(max(1, remaining * 1000)), &ports, &payload, &senderPID)
            if result == MACH_RCV_TIMED_OUT {
                throw SurfaceTransportError.timedOut("the surface message of generation \(generation)")
            }
            if result == KERN_INVALID_ARGUMENT { continue }      // a malformed message was destroyed
            guard result == KERN_SUCCESS else {
                throw SurfaceTransportError.mach(operation: "mach_msg receive", code: result)
            }
            let received = Int(payload.count)
            func releasePorts() { for index in 0..<received { dg_port_release(ports[index]) } }
            guard senderPID == sender else {
                releasePorts()
                foreignMessages += 1
                continue
            }
            if Int(payload.generation) < generation {
                releasePorts()
                continue
            }
            guard Int(payload.generation) == generation, received == count else {
                releasePorts()
                throw SurfaceTransportError.countMismatch(announced: count, received: received)
            }
            var surfaces: [SurfaceHandle] = []
            var failure: SurfaceTransportError?
            for index in 0..<received {
                // The lookup takes its own reference on the kernel object; our send right is no
                // longer needed afterwards, whether or not the lookup worked.
                let surface = IOSurfaceLookupFromMachPort(ports[index])
                dg_port_release(ports[index])
                guard let surface else {
                    failure = failure ?? .lookupFailed(index: index)
                    continue
                }
                if let problem = SceneSurface.problem(with: surface, expectedWidth: width, expectedHeight: height) {
                    failure = failure ?? .badSurface("surface \(index): \(problem)")
                }
                surfaces.append(SurfaceHandle(surface))
            }
            if let failure { throw failure }
            return surfaces
        }
    }
}

/// Host end of the transports.
public enum SurfaceSender {
    /// Sends the pool to the client's rendezvous name in one Mach message.
    public static func send(_ surfaces: [SurfaceHandle], to name: String, generation: Int,
                            width: Int, height: Int, timeout: TimeInterval = 5) throws {
        var ports: [mach_port_t] = []
        defer { for port in ports { dg_port_release(port) } }
        for handle in surfaces {
            let port = IOSurfaceCreateMachPort(handle.surface)
            guard port != 0 else { throw SurfaceTransportError.mach(operation: "IOSurfaceCreateMachPort", code: KERN_FAILURE) }
            ports.append(port)
        }
        let result = dg_rendezvous_send(name, ports, UInt32(ports.count), UInt32(generation), UInt32(width),
                                        UInt32(height), UInt32(max(1, timeout * 1000)))
        guard result == KERN_SUCCESS else {
            throw SurfaceTransportError.mach(operation: "sending the surface message to \(name)", code: result)
        }
    }
}

/// Client end of the `global-id` fallback.
public enum GlobalSurfaceLookup {
    public static func lookup(ids: [UInt32], width: Int, height: Int) throws -> [SurfaceHandle] {
        var surfaces: [SurfaceHandle] = []
        for (index, id) in ids.enumerated() {
            guard let surface = IOSurfaceLookup(id) else { throw SurfaceTransportError.lookupFailed(index: index) }
            if let problem = SceneSurface.problem(with: surface, expectedWidth: width, expectedHeight: height) {
                throw SurfaceTransportError.badSurface("surface \(index): \(problem)")
            }
            surfaces.append(SurfaceHandle(surface))
        }
        return surfaces
    }
}

/// Mach port names held by this process, by kind. Used to prove that nothing leaks.
public struct PortCounts: Sendable, Equatable, CustomStringConvertible {
    public var send = 0
    public var receive = 0
    public var sendOnce = 0
    public var dead = 0
    public var total = 0

    public static func current() -> PortCounts {
        var send: UInt32 = 0, receive: UInt32 = 0, once: UInt32 = 0, dead: UInt32 = 0, total: UInt32 = 0
        guard dg_port_counts(&send, &receive, &once, &dead, &total) == 0 else { return PortCounts() }
        return PortCounts(send: Int(send), receive: Int(receive), sendOnce: Int(once), dead: Int(dead), total: Int(total))
    }

    public var description: String {
        "\(total) names (send \(send), receive \(receive), send-once \(sendOnce), dead \(dead))"
    }
}
