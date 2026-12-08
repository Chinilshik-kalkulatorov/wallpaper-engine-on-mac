import Foundation
import IOSurface
import Metal
import QuartzCore
import SceneHostKit
import Testing

/// SceneSurfaceLayer rendered without a window, through CARenderer into a Metal texture.
@Suite(.serialized) struct SurfaceLayerTests {
    static let yellow = PixelRGBA(255, 255, 0), magenta = PixelRGBA(255, 0, 255)

    /// Quarters as in the test pattern (top-left red, top-right green, bottom-left blue,
    /// bottom-right white), plus a yellow band over the 40 leftmost columns.
    private func makePatternSurface(width: Int, height: Int) throws -> IOSurfaceRef {
        let surface = try #require(SceneSurface.make(width: width, height: height))
        IOSurfaceLock(surface, [], nil)
        let stride = IOSurfaceGetBytesPerRow(surface)
        let base = IOSurfaceGetBaseAddress(surface)
        func packed(_ p: PixelRGBA) -> UInt32 { UInt32(p.blue) | UInt32(p.green) << 8 | UInt32(p.red) << 16 | 0xFF00_0000 }
        for y in 0..<height {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let colour: PixelRGBA
                if x < 40 { colour = Self.yellow }
                else if y < height / 2 { colour = x < width / 2 ? red : green }
                else { colour = x < width / 2 ? blue : white }
                row[x] = packed(colour)
            }
        }
        IOSurfaceUnlock(surface, [], nil)
        return surface
    }

    private func solidSurface(_ colour: PixelRGBA) throws -> IOSurfaceRef {
        let surface = try #require(SceneSurface.make(width: 16, height: 16))
        IOSurfaceLock(surface, [], nil)
        var value = UInt32(colour.blue) | UInt32(colour.green) << 8 | UInt32(colour.red) << 16 | 0xFF00_0000
        memset_pattern4(IOSurfaceGetBaseAddress(surface), &value, IOSurfaceGetBytesPerRow(surface) * 16)
        IOSurfaceUnlock(surface, [], nil)
        return surface
    }

    /// Renders a layer tree of `width` x `height` points at scale 1 and returns a pixel reader in
    /// DISPLAY coordinates: (0, 0) is the corner where the tree's own top-left marker shows up.
    ///
    /// The tree gets a magenta marker layer at its top-left corner in Core Animation's own
    /// coordinates (y up on macOS). Where the marker lands in the texture tells which texture row
    /// is the top of the picture, so the test does not assume anything about CARenderer's row order.
    private func render(_ content: CALayer, width: Int, height: Int) throws -> (Int, Int) -> PixelRGBA {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let markerStrip = 20
        let totalWidth = width + markerStrip
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: totalWidth,
                                                                  height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))

        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: totalWidth, height: height)
        root.anchorPoint = .zero
        root.position = .zero
        root.backgroundColor = CGColor(gray: 0.5, alpha: 1)
        let marker = CALayer()
        marker.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        marker.frame = CGRect(x: 0, y: height - 10, width: 10, height: 10)        // top-left, y up
        root.addSublayer(marker)
        content.frame = CGRect(x: markerStrip, y: 0, width: width, height: height)
        root.addSublayer(content)

        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: space,
                                                                 kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.bounds
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        // The renderer used our queue; an empty buffer behind its work tells us when that is done.
        let sync = try #require(queue.makeCommandBuffer())
        sync.commit()
        sync.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: totalWidth * height * 4)
        texture.getBytes(&bytes, bytesPerRow: totalWidth * 4,
                         from: MTLRegionMake2D(0, 0, totalWidth, height), mipmapLevel: 0)
        func raw(_ x: Int, _ y: Int) -> PixelRGBA {
            let offset = (y * totalWidth + x) * 4
            return PixelRGBA(bytes[offset + 2], bytes[offset + 1], bytes[offset], bytes[offset + 3])
        }
        let markerAtRowZero = raw(5, 5).isClose(to: Self.magenta, tolerance: 3)
        let markerAtLastRow = raw(5, height - 6).isClose(to: Self.magenta, tolerance: 3)
        try #require(markerAtRowZero != markerAtLastRow, "the marker must show in exactly one corner: \(raw(5, 5)) / \(raw(5, height - 6))")
        return { x, y in raw(x + markerStrip, markerAtRowZero ? y : height - 1 - y) }
    }

    /// Row 0 of the surface is the top row of the picture, and red is red.
    @Test func theLayerShowsASurfaceUprightInTheRightColours() throws {
        let surface = try makePatternSurface(width: 200, height: 100)
        let layer = SceneSurfaceLayer()
        layer.fill = .stretch
        layer.show(surface: surface, frameNumber: 7)
        #expect(layer.frameNumber == 7)
        let pixel = try render(layer, width: 200, height: 100)
        #expect(pixel(70, 25).isClose(to: red, tolerance: 2), "top-left quarter: \(pixel(70, 25))")
        #expect(pixel(150, 25).isClose(to: green, tolerance: 2), "top-right quarter: \(pixel(150, 25))")
        #expect(pixel(70, 75).isClose(to: blue, tolerance: 2), "bottom-left quarter: \(pixel(70, 75))")
        #expect(pixel(150, 75).isClose(to: white, tolerance: 2), "bottom-right quarter: \(pixel(150, 75))")
        #expect(pixel(10, 50).isClose(to: Self.yellow, tolerance: 2), "left band: \(pixel(10, 50))")
    }

    /// A 200x100 surface in a layer of 100x100 points.
    @Test func coverCropsAndStretchSqueezes() throws {
        let surface = try makePatternSurface(width: 200, height: 100)
        let cover = SceneSurfaceLayer()
        cover.show(surface: surface)
        #expect(cover.fill == .cover, "cover is the default, as for a wallpaper")
        var pixel = try render(cover, width: 100, height: 100)
        // Scale 1, the middle 100 columns show: surface columns 50..<150. The yellow band is cut off.
        #expect(pixel(5, 25).isClose(to: red, tolerance: 2), "\(pixel(5, 25))")
        #expect(pixel(45, 25).isClose(to: red, tolerance: 2), "\(pixel(45, 25))")
        #expect(pixel(55, 25).isClose(to: green, tolerance: 2), "\(pixel(55, 25))")
        #expect(pixel(5, 75).isClose(to: blue, tolerance: 2), "\(pixel(5, 75))")
        #expect(pixel(95, 75).isClose(to: white, tolerance: 2), "\(pixel(95, 75))")

        let stretch = SceneSurfaceLayer()
        stretch.fill = .stretch
        stretch.show(surface: surface)
        pixel = try render(stretch, width: 100, height: 100)
        // Everything shows, squeezed to half its width: the yellow band is columns 0..<20.
        #expect(pixel(5, 25).isClose(to: Self.yellow, tolerance: 2), "\(pixel(5, 25))")
        #expect(pixel(35, 25).isClose(to: red, tolerance: 2), "\(pixel(35, 25))")
        #expect(pixel(75, 25).isClose(to: green, tolerance: 2), "\(pixel(75, 25))")
        #expect(pixel(75, 75).isClose(to: white, tolerance: 2), "\(pixel(75, 75))")
    }

    /// A surface smaller than the layer is scaled up to fill it (a 2x display showing a surface
    /// of the panel's pixel size is the same thing the other way round).
    @Test func aSmallSurfaceFillsALargerLayer() throws {
        let surface = try makePatternSurface(width: 200, height: 100)
        let layer = SceneSurfaceLayer()
        layer.show(surface: surface)
        let pixel = try render(layer, width: 400, height: 200)
        #expect(pixel(40, 50).isClose(to: Self.yellow, tolerance: 2), "\(pixel(40, 50))")
        #expect(pixel(150, 50).isClose(to: red, tolerance: 2), "\(pixel(150, 50))")
        #expect(pixel(300, 50).isClose(to: green, tolerance: 2), "\(pixel(300, 50))")
        #expect(pixel(150, 150).isClose(to: blue, tolerance: 2), "\(pixel(150, 150))")
        #expect(pixel(300, 150).isClose(to: white, tolerance: 2), "\(pixel(300, 150))")
    }

    @Test func aNewFrameReplacesTheOldOneAtOnce() throws {
        let layer = SceneSurfaceLayer()
        layer.fill = .stretch
        layer.show(surface: try solidSurface(red))
        var pixel = try render(layer, width: 64, height: 64)
        #expect(pixel(32, 32).isClose(to: red, tolerance: 2))
        layer.show(surface: try solidSurface(blue))
        pixel = try render(layer, width: 64, height: 64)
        #expect(pixel(32, 32).isClose(to: blue, tolerance: 2), "no cross-fade: \(pixel(32, 32))")
        layer.clear()
        pixel = try render(layer, width: 64, height: 64)
        #expect(pixel(32, 32).isClose(to: PixelRGBA(0, 0, 0), tolerance: 2), "black when nothing is shown: \(pixel(32, 32))")
    }

    /// Increment 7 (the agent's layout `span`): one surface on several layers, each showing its
    /// part through `contentsRect`, following every new frame and `clear`, without a mark of its own.
    @Test func replicasShowTheirPartOfEveryFrameAndTakeNoMarkOfTheirOwn() throws {
        let surface = try makePatternSurface(width: 200, height: 100)
        let layer = SceneSurfaceLayer()
        layer.fill = .stretch
        let left = layer.makeReplica(contentsRect: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        let right = layer.makeReplica(contentsRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        #expect(layer.replicas.count == 2 && left.contentsGravity == .resize, "a replica takes the fill of its layer")
        let before = IOSurfaceGetUseCount(surface)
        layer.show(surface: surface)
        #expect(IOSurfaceGetUseCount(surface) == before + 1, "one mark, the layer's own, whatever the number of replicas")
        var pixel = try render(left, width: 100, height: 100)
        // The left half of the frame: the yellow band (columns 0..<40 of 200 = 0..<20 of 100 here), then red and blue.
        #expect(pixel(5, 25).isClose(to: Self.yellow, tolerance: 2), "\(pixel(5, 25))")
        #expect(pixel(70, 25).isClose(to: red, tolerance: 2), "\(pixel(70, 25))")
        #expect(pixel(70, 75).isClose(to: blue, tolerance: 2), "\(pixel(70, 75))")
        pixel = try render(right, width: 100, height: 100)
        #expect(pixel(30, 25).isClose(to: green, tolerance: 2), "\(pixel(30, 25))")
        #expect(pixel(70, 75).isClose(to: white, tolerance: 2), "\(pixel(70, 75))")

        // The next frame reaches the replicas too.
        layer.show(surface: try solidSurface(blue))
        pixel = try render(right, width: 50, height: 50)
        #expect(pixel(25, 25).isClose(to: blue, tolerance: 2), "\(pixel(25, 25))")
        layer.fill = .cover
        #expect(right.contentsGravity == .resizeAspectFill)

        // A replica that is removed stops following; `clear` empties the others.
        layer.removeReplica(left)
        #expect(layer.replicas.count == 1 && left.contents == nil)
        layer.show(surface: surface)
        #expect(left.contents == nil && right.contents != nil)
        layer.clear()
        #expect(right.contents == nil, "clear reaches the replicas")
        #expect(IOSurfaceGetUseCount(surface) == before, "every mark given back")
    }

    /// The layer keeps the surface it shows and the one before it marked in use, and lets go of
    /// older ones: that is what stops the host from drawing into them.
    @Test func theLayerHoldsTwoSurfacesInUse() throws {
        let a = try solidSurface(red), b = try solidSurface(green), c = try solidSurface(blue)
        let base = (IOSurfaceGetUseCount(a), IOSurfaceGetUseCount(b), IOSurfaceGetUseCount(c))
        var layer: SceneSurfaceLayer? = SceneSurfaceLayer()
        layer?.show(surface: a)
        #expect(IOSurfaceGetUseCount(a) == base.0 + 1)
        #expect(IOSurfaceIsInUse(a))
        layer?.show(surface: b)
        #expect(IOSurfaceGetUseCount(a) == base.0 + 1 && IOSurfaceGetUseCount(b) == base.1 + 1)
        layer?.show(surface: c)
        #expect(IOSurfaceGetUseCount(a) == base.0, "the surface from two frames ago is released")
        #expect(IOSurfaceGetUseCount(b) == base.1 + 1 && IOSurfaceGetUseCount(c) == base.2 + 1)
        // Showing the same surface again must not lose count.
        layer?.show(surface: c)
        #expect(IOSurfaceGetUseCount(b) == base.1 && IOSurfaceGetUseCount(c) == base.2 + 2)
        layer?.clear()
        #expect(IOSurfaceGetUseCount(c) == base.2)
        layer = nil
        // A layer that goes away releases what it held. Core Animation keeps a layer that was
        // changed outside an explicit transaction in the thread's implicit transaction until that
        // is committed; on a thread without a run loop (this test) only a flush commits it.
        // Measured with a probe on 2026-11-18: alive after the pool, released by the flush.
        weak var released: SceneSurfaceLayer?
        autoreleasepool {
            let shortLived = SceneSurfaceLayer()
            released = shortLived
            shortLived.show(surface: a)
            shortLived.show(surface: b)
            #expect(IOSurfaceGetUseCount(a) == base.0 + 1 && IOSurfaceGetUseCount(b) == base.1 + 1)
        }
        CATransaction.flush()
        #expect(released == nil, "the layer was deallocated")
        #expect(IOSurfaceGetUseCount(a) == base.0 && IOSurfaceGetUseCount(b) == base.1)
    }
}
