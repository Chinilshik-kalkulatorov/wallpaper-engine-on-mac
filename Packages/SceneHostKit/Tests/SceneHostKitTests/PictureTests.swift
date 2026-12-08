import Foundation
import IOSurface
import SceneHostKit
import Testing

/// What a client needs to look at a frame (increment 5: the agent's picture check): several
/// pixels read under one lock, and a test host that can draw a picture with nothing in it
/// (`--picture flat`) or one that begins like that and becomes the pattern (`--picture
/// flat-for=<seconds>`, a scene that fades in). The load reports success in every case: that is
/// the point of the check.
@Suite(.serialized) struct PictureTests {
    @Test func severalPixelsAreReadUnderOneLock() throws {
        let surface = try #require(SceneSurface.make(width: 8, height: 4))
        #expect(IOSurfaceLock(surface, [], nil) == KERN_SUCCESS)
        let base = IOSurfaceGetBaseAddress(surface), stride = IOSurfaceGetBytesPerRow(surface)
        for y in 0..<4 {
            for x in 0..<8 {
                let p = base.advanced(by: y * stride + x * 4).assumingMemoryBound(to: UInt8.self)
                // blue, green, red, alpha in memory.
                p[0] = UInt8(x); p[1] = UInt8(y); p[2] = UInt8(10 * x + y); p[3] = 255
            }
        }
        IOSurfaceUnlock(surface, [], nil)
        let places = [(x: 0, y: 0), (x: 7, y: 3), (x: 3, y: 2)]
        let pixels = try #require(SceneSurface.pixels(surface, at: places))
        #expect(pixels == [PixelRGBA(0, 0, 0), PixelRGBA(73, 3, 7), PixelRGBA(32, 2, 3)], "\(pixels)")
        // The same as the single read.
        for (place, pixel) in zip(places, pixels) { #expect(SceneSurface.pixel(surface, x: place.x, y: place.y) == pixel) }
        #expect(SceneSurface.pixels(surface, at: []) == [])
        // A place outside the surface: nothing is read.
        #expect(SceneSurface.pixels(surface, at: [(x: 8, y: 0)]) == nil)
        #expect(SceneSurface.pixels(surface, at: [(x: 0, y: -1)]) == nil)
        // The surface is not kept in use by a read.
        #expect(!IOSurfaceIsInUse(surface))
    }

    /// Every frame is one colour, and the load says nothing about it.
    @Test func aFlatPictureIsOneColourEverywhereInEveryFrame() async throws {
        for (argument, colour) in [("flat", PixelRGBA(0, 0, 0)), ("flat=10,200,30", PixelRGBA(10, 200, 30))] {
            try await withLoadedHost(extra: ["--picture", argument]) { _, recorder, loaded, _ in
                #expect(loaded.ok && loaded.issues.isEmpty && loaded.unresolved.isEmpty, "the load itself is fine")
                recorder.sampleAlso([(0, 0), (255, 159), (128, 80), (3, 150)])
                recorder.clearFrames()
                #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 10 })
                let frames = recorder.frames.suffix(8)
                for frame in frames {
                    #expect(frame.quarters == [colour, colour, colour, colour], "\(argument): \(frame.quarters)")
                    #expect(frame.extra == [colour, colour, colour, colour], "\(argument): \(frame.extra)")
                }
                #expect(Set(frames.map(\.number)).count == frames.count, "the frames keep coming")
            }
        }
    }

    /// Black for the first seconds of the scene clock after a load, the pattern afterwards.
    @Test func aPictureThatFadesInIsFlatFirstAndThePatternLater() async throws {
        try await withLoadedHost(extra: ["--picture", "flat-for=0.8"]) { client, recorder, _, item in
            let black = PixelRGBA(0, 0, 0)
            #expect(await TestSupport.waitUntil(timeout: 5) { !recorder.frames.isEmpty })
            let first = try #require(recorder.frames.first)
            #expect(first.quarters == [black, black, black, black], "\(first.quarters)")
            #expect(await TestSupport.waitUntil(timeout: 6) { recorder.frames.last?.quarters == [red, green, blue, white] },
                    "\(String(describing: recorder.frames.last?.quarters))")
            let turned = try #require(recorder.frames.first { $0.quarters == [red, green, blue, white] })
            #expect(turned.time - first.time >= 0.8 - 0.05, "not before its time: \(turned.time - first.time) s")
            // A new load begins flat again.
            recorder.clearFrames()
            _ = try await client.load(LoadParameters(item: item.path, assets: nil, width: 256, height: 160, fps: 60, properties: [:]))
            #expect(await TestSupport.waitUntil(timeout: 5) { !recorder.frames.isEmpty })
            #expect(recorder.frames.first { $0.generation != first.generation }?.quarters == [black, black, black, black]
                    || recorder.frames.first?.quarters == [black, black, black, black])
        }
    }

    // MARK: The whole frame (review of increment 5: a look at a few hundred points misses a thin line)

    /// Writes one pixel (red, green, blue, alpha) into a surface.
    private func put(_ surface: IOSurfaceRef, x: Int, y: Int, _ pixel: PixelRGBA) {
        #expect(IOSurfaceLock(surface, [], nil) == KERN_SUCCESS)
        let p = IOSurfaceGetBaseAddress(surface).advanced(by: y * IOSurfaceGetBytesPerRow(surface) + x * 4)
            .assumingMemoryBound(to: UInt8.self)
        p[0] = pixel.blue; p[1] = pixel.green; p[2] = pixel.red; p[3] = pixel.alpha
        IOSurfaceUnlock(surface, [], nil)
    }

    private func fill(_ surface: IOSurfaceRef, _ colour: (Int, Int) -> PixelRGBA) {
        #expect(IOSurfaceLock(surface, [], nil) == KERN_SUCCESS)
        let base = IOSurfaceGetBaseAddress(surface), stride = IOSurfaceGetBytesPerRow(surface)
        for y in 0..<IOSurfaceGetHeight(surface) {
            for x in 0..<IOSurfaceGetWidth(surface) {
                let pixel = colour(x, y)
                let p = base.advanced(by: y * stride + x * 4).assumingMemoryBound(to: UInt8.self)
                p[0] = pixel.blue; p[1] = pixel.green; p[2] = pixel.red; p[3] = pixel.alpha
            }
        }
        IOSurfaceUnlock(surface, [], nil)
    }

    /// One pixel that differs is found wherever it is: the first and the last pixel, the end of
    /// a row, a row deep inside a band of rows, the last row.
    @Test func theColourRangeCoversEveryPixelOfAFrame() throws {
        // 301 pixels wide, so that a row has padding behind its pixels on this machine or not;
        // 200 rows, more than three bands.
        let surface = try #require(SceneSurface.make(width: 301, height: 200))
        let grey = PixelRGBA(40, 50, 60)
        for place in [(0, 0), (300, 0), (0, 199), (300, 199), (150, 67), (1, 63), (299, 64), (77, 128), (12, 191)] {
            fill(surface) { _, _ in grey }
            let flat = try #require(SceneSurface.colourRange(surface))
            #expect(flat == ColourRange(lowest: grey, highest: grey) && flat.spread == 0 && flat.complete, "\(flat)")
            put(surface, x: place.0, y: place.1, PixelRGBA(40, 59, 60))
            let found = try #require(SceneSurface.colourRange(surface))
            #expect(found.lowest == grey && found.highest == PixelRGBA(40, 59, 60) && found.spread == 9 && found.complete,
                    "one pixel at \(place): \(found)")
            // With a limit the answer is the same: the pixel is beyond it.
            #expect((SceneSurface.colourRange(surface, stopBeyond: 2)?.spread ?? 0) > 2, "one pixel at \(place) with a limit")
        }
        #expect(!IOSurfaceIsInUse(surface), "the surface is not kept in use by a read")
    }

    @Test func theColourRangeSaysHowFarApartTheColoursAre() throws {
        let surface = try #require(SceneSurface.make(width: 64, height: 150))
        // Noise of one or two levels in every pixel: read to the end, spread 2.
        fill(surface) { x, y in PixelRGBA(UInt8(100 + (x + y) % 3), 7, UInt8(200 - (x * y) % 2)) }
        let noise = try #require(SceneSurface.colourRange(surface, stopBeyond: 2))
        #expect(noise.lowest == PixelRGBA(100, 7, 199) && noise.highest == PixelRGBA(102, 7, 200) && noise.spread == 2 && noise.complete,
                "\(noise)")
        // Alpha is not a colour.
        fill(surface) { x, _ in PixelRGBA(9, 9, 9, UInt8(x)) }
        #expect(SceneSurface.colourRange(surface) == ColourRange(lowest: PixelRGBA(9, 9, 9), highest: PixelRGBA(9, 9, 9)))
        // A picture: with a limit the reading ends in the first band of rows, without one it
        // covers the frame.
        fill(surface) { x, y in PixelRGBA(UInt8(x * 4), UInt8(y), 0) }
        let early = try #require(SceneSurface.colourRange(surface, stopBeyond: 2))
        #expect(!early.complete && early.spread == 252 && early.highest.green == 63, "the first band of 64 rows: \(early)")
        let whole = try #require(SceneSurface.colourRange(surface))
        #expect(whole.complete && whole.lowest == PixelRGBA(0, 0, 0) && whole.highest == PixelRGBA(252, 149, 0), "\(whole)")
        // One row and one pixel are frames too.
        let row = try #require(SceneSurface.make(width: 5, height: 1))
        fill(row) { x, _ in PixelRGBA(0, 0, UInt8(x)) }
        #expect(SceneSurface.colourRange(row)?.spread == 4)
        let dot = try #require(SceneSurface.make(width: 1, height: 1))
        fill(dot) { _, _ in PixelRGBA(1, 2, 3) }
        #expect(SceneSurface.colourRange(dot) == ColourRange(lowest: PixelRGBA(1, 2, 3), highest: PixelRGBA(1, 2, 3)))
    }

    @Test func aSurfaceThatIsNotAFrameHasNoColourRange() throws {
        // One byte per pixel: not the frame format.
        let properties: [String: Any] = [kIOSurfaceWidth as String: 16, kIOSurfaceHeight as String: 16,
                                         kIOSurfaceBytesPerElement as String: 1, kIOSurfacePixelFormat as String: UInt32(0x4C30_3038)]
        let other = try #require(IOSurfaceCreate(properties as CFDictionary))
        #expect(SceneSurface.colourRange(other) == nil)
        #expect(SceneSurface.pixels(other, at: [(x: 0, y: 0)]) == nil)
    }

    /// A thin line and a small dot: black everywhere else, and the range of the frame shows them.
    @Test func aLineAndADotAreDrawnWhereTheHostSays() async throws {
        let black = PixelRGBA(0, 0, 0)
        // 256x160: the line begins at row 53, the dot at column 85 of that row.
        for (argument, inside, outside) in [("line=2", [(0, 53), (255, 54), (128, 53)], [(0, 52), (255, 55), (128, 100)]),
                                            ("dot=3", [(85, 53), (87, 55), (86, 54)], [(84, 53), (88, 55), (86, 52), (86, 56), (128, 100)])] {
            try await withLoadedHost(extra: ["--picture", argument]) { _, recorder, loaded, _ in
                #expect(loaded.ok && loaded.issues.isEmpty, "the load itself is fine")
                let ranges = LockedRanges()
                recorder.setFrameHook { frame in ranges.add(SceneSurface.colourRange(frame.surface, stopBeyond: 2)) }
                recorder.sampleAlso(inside + outside)
                recorder.clearFrames()
                #expect(await TestSupport.waitUntil(timeout: 5) { recorder.frames.count >= 6 })
                recorder.setFrameHook(nil)
                for frame in recorder.frames.suffix(4) {
                    #expect(frame.quarters == [black, black, black, black], "\(argument): \(frame.quarters)")
                    #expect(Array(frame.extra.prefix(inside.count)) == inside.map { _ in white }, "\(argument): \(frame.extra)")
                    #expect(Array(frame.extra.suffix(outside.count)) == outside.map { _ in black }, "\(argument): \(frame.extra)")
                }
                let seen = ranges.all
                #expect(!seen.isEmpty && seen.allSatisfy { ($0?.spread ?? 0) == 255 }, "\(argument): the whole frame shows it: \(seen)")
            }
        }
    }

    @Test func aPictureArgumentThatMakesNoSenseIsAUsageError() async throws {
        for argument in ["nothing", "flat=1,2", "flat=1,2,300", "flat-for=soon", "flat-for", "line", "line=0", "dot=small", "dot=-3"] {
            let process = Process()
            process.executableURL = TestSupport.testHost
            process.arguments = ["--picture", argument]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 64, "--picture \(argument): status \(process.terminationStatus)")
        }
    }
}

/// Colour ranges collected on the delivery queue of a client.
private final class LockedRanges: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [ColourRange?] = []
    func add(_ range: ColourRange?) { lock.withLock { list.append(range) } }
    var all: [ColourRange?] { lock.withLock { list } }
}
