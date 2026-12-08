import CoreGraphics
import Foundation
import IOSurface
import SceneHostKit
import SceneHostRuntime
import Testing

@Suite struct SurfaceTests {
    @Test func aPoolSurfaceHasTheProtocolFormat() throws {
        let surface = try #require(SceneSurface.make(width: 64, height: 48))
        #expect(IOSurfaceGetWidth(surface) == 64)
        #expect(IOSurfaceGetHeight(surface) == 48)
        #expect(IOSurfaceGetPixelFormat(surface) == 0x4247_5241)     // 'BGRA'
        #expect(IOSurfaceGetBytesPerElement(surface) == 4)
        #expect(SceneSurface.problem(with: surface, expectedWidth: 64, expectedHeight: 48) == nil)
        #expect(SceneSurface.problem(with: surface, expectedWidth: 48, expectedHeight: 48) != nil)
        // Tagged sRGB.
        let tag = try #require(IOSurfaceCopyValue(surface, kIOSurfaceColorSpace))
        let space = try #require(CGColorSpace(propertyListPlist: tag))
        #expect((space.name as String?) == (CGColorSpace.sRGB as String))
        // A new surface says "drawing": no client may take it for a frame.
        #expect(SceneSurface.frameNumber(surface) == SceneHostProtocolVersion.frameAttachmentDrawing)
        SceneSurface.setFrameNumber(surface, 77)
        #expect(SceneSurface.frameNumber(surface) == 77)
    }

    @Test func impossibleSizesAreRefused() {
        #expect(SceneSurface.make(width: 0, height: 10) == nil)
        #expect(SceneSurface.make(width: 10, height: -1) == nil)
        #expect(SceneSurface.make(width: 20_000, height: 10) == nil)
    }

    /// Memory order is blue, green, red, alpha; row 0 is the top row.
    @Test func pixelAccessMatchesTheMemoryLayout() throws {
        let surface = try #require(SceneSurface.make(width: 8, height: 4))
        IOSurfaceLock(surface, [], nil)
        let base = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
        let stride = IOSurfaceGetBytesPerRow(surface)
        memset(base, 0, stride * 4)
        // Pixel (x 3, y 1): blue 10, green 20, red 30, alpha 255.
        let p = base + stride * 1 + 3 * 4
        p[0] = 10; p[1] = 20; p[2] = 30; p[3] = 255
        IOSurfaceUnlock(surface, [], nil)
        #expect(SceneSurface.pixel(surface, x: 3, y: 1) == PixelRGBA(30, 20, 10, 255))
        #expect(SceneSurface.pixel(surface, x: 3, y: 2) == PixelRGBA(0, 0, 0, 0))
        #expect(SceneSurface.pixel(surface, x: 8, y: 0) == nil)
        let copy = try #require(SceneSurface.copyBGRA(surface))
        #expect(copy.count == 8 * 4 * 4)
        #expect(Array(copy[(8 * 4 + 12)..<(8 * 4 + 16)]) == [10, 20, 30, 255])
    }
}

@Suite struct HostSurfacePoolTests {
    @Test func theHostNeverTakesASurfaceThatIsInUseOrWasPublishedLast() throws {
        let pool = try #require(HostSurfacePool(generation: 1, width: 32, height: 32, count: 3, global: false))
        let first = try #require(pool.acquire())
        pool.publish(index: first, frame: 1)
        #expect(SceneSurface.frameNumber(pool.surfaces[first].surface) == 1)

        // The client takes the published surface.
        IOSurfaceIncrementUseCount(pool.surfaces[first].surface)
        let second = try #require(pool.acquire())
        #expect(second != first)
        #expect(SceneSurface.frameNumber(pool.surfaces[second].surface) == SceneHostProtocolVersion.frameAttachmentDrawing)
        pool.publish(index: second, frame: 2)

        // First is in use, second was published last: only the third is free.
        let third = try #require(pool.acquire())
        #expect(Set([first, second, third]).count == 3)
        pool.publish(index: third, frame: 3)

        // First in use, third published last: second is free again (the client never took it).
        #expect(pool.acquire() == second)
        pool.publish(index: second, frame: 4)

        // The client now holds first and third, second was published last: nothing is free.
        IOSurfaceIncrementUseCount(pool.surfaces[third].surface)
        #expect(pool.acquire() == nil)
        // A surface in use keeps its frame stamp: the host did not start to draw into it.
        #expect(SceneSurface.frameNumber(pool.surfaces[third].surface) == 3)

        // The client lets go of the first one.
        IOSurfaceDecrementUseCount(pool.surfaces[first].surface)
        #expect(pool.acquire() == first)
        IOSurfaceDecrementUseCount(pool.surfaces[third].surface)
    }
}

@Suite(.serialized) struct RendezvousTests {
    private func makePool(_ count: Int, width: Int = 32, height: Int = 16) throws -> [SurfaceHandle] {
        try (0..<count).map { _ in SurfaceHandle(try #require(SceneSurface.make(width: width, height: height))) }
    }

    /// Both ends in this process: the sender id is our own.
    @Test func surfacesArriveInOrderWithTheirPixels() throws {
        let rendezvous = try SurfaceRendezvous()
        let pool = try makePool(3)
        for (index, handle) in pool.enumerated() {
            IOSurfaceLock(handle.surface, [], nil)
            IOSurfaceGetBaseAddress(handle.surface).assumingMemoryBound(to: UInt32.self)[5] = 0xFF00_0000 | UInt32(index + 1)
            IOSurfaceUnlock(handle.surface, [], nil)
        }
        try SurfaceSender.send(pool, to: rendezvous.name, generation: 1, width: 32, height: 16)
        let received = try rendezvous.receive(generation: 1, count: 3, width: 32, height: 16, sender: getpid(), timeout: 2)
        #expect(received.map(\.id) == pool.map(\.id))
        for (index, handle) in received.enumerated() {
            #expect(SceneSurface.pixel(handle.surface, x: 5, y: 0) == PixelRGBA(0, 0, UInt8(index + 1), 255))
        }
    }

    /// A message from any process but the expected sender is never taken for the pool, and is
    /// skipped rather than reported as an error, so that another process cannot end a host by
    /// sending one (review finding 7; the end-to-end case is in `Robustness`).
    @Test func aMessageFromAnotherProcessIsSkipped() throws {
        let rendezvous = try SurfaceRendezvous()
        try SurfaceSender.send(try makePool(3), to: rendezvous.name, generation: 1, width: 32, height: 16)
        do {
            _ = try rendezvous.receive(generation: 1, count: 3, width: 32, height: 16, sender: 1, timeout: 0.5)
            Issue.record("a message from another process was accepted")
        } catch SurfaceTransportError.timedOut {
        }
        #expect(rendezvous.foreignMessages == 1)
    }

    @Test func olderGenerationsAreSkipped() throws {
        let rendezvous = try SurfaceRendezvous()
        let old = try makePool(3), new = try makePool(3)
        try SurfaceSender.send(old, to: rendezvous.name, generation: 1, width: 32, height: 16)
        try SurfaceSender.send(new, to: rendezvous.name, generation: 2, width: 32, height: 16)
        let received = try rendezvous.receive(generation: 2, count: 3, width: 32, height: 16, sender: getpid(), timeout: 2)
        #expect(received.map(\.id) == new.map(\.id))
    }

    @Test func aWrongSizeOrCountIsAnError() throws {
        let rendezvous = try SurfaceRendezvous()
        try SurfaceSender.send(try makePool(3, width: 48), to: rendezvous.name, generation: 1, width: 32, height: 16)
        #expect(throws: SurfaceTransportError.self) {
            _ = try rendezvous.receive(generation: 1, count: 3, width: 32, height: 16, sender: getpid(), timeout: 1)
        }
        try SurfaceSender.send(try makePool(4), to: rendezvous.name, generation: 2, width: 32, height: 16)
        #expect(throws: SurfaceTransportError.self) {
            _ = try rendezvous.receive(generation: 2, count: 3, width: 32, height: 16, sender: getpid(), timeout: 1)
        }
    }

    @Test func nothingSentMeansATimeout() throws {
        let rendezvous = try SurfaceRendezvous()
        let start = Date()
        #expect(throws: SurfaceTransportError.self) {
            _ = try rendezvous.receive(generation: 1, count: 3, width: 32, height: 16, sender: getpid(), timeout: 0.2)
        }
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func sendingToANameNobodyRegisteredFails() throws {
        #expect(throws: SurfaceTransportError.self) {
            try SurfaceSender.send(try makePool(3), to: "dev.driftglass.scenehost.nobody.\(getpid())", generation: 1,
                                   width: 32, height: 16, timeout: 0.5)
        }
    }

    @Test func rendezvousNamesAreUniqueAndGoAwayWithTheObject() throws {
        var first: SurfaceRendezvous? = try SurfaceRendezvous()
        let second = try SurfaceRendezvous()
        let name = try #require(first?.name)
        #expect(name != second.name)
        #expect(name.utf8.count < 128)
        first = nil
        #expect(throws: SurfaceTransportError.self) {
            try SurfaceSender.send(try makePool(3), to: name, generation: 1, width: 32, height: 16, timeout: 0.5)
        }
    }

    /// 500 pools of three surfaces sent and received in one process: the number of Mach port
    /// names this process holds must be the same afterwards.
    @Test func portRightsDoNotAccumulate() throws {
        let rendezvous = try SurfaceRendezvous()
        func cycle(_ generation: Int) throws {
            let pool = try makePool(3)
            try SurfaceSender.send(pool, to: rendezvous.name, generation: generation, width: 32, height: 16)
            let received = try rendezvous.receive(generation: generation, count: 3, width: 32, height: 16,
                                                  sender: getpid(), timeout: 2)
            #expect(received.count == 3)
        }
        for generation in 1...20 { try cycle(generation) }       // warm-up: caches settle
        let before = PortCounts.current()
        for generation in 21...520 { try cycle(generation) }
        let after = PortCounts.current()
        // Other tests of this process run at the same time and may hold a few ports of their own
        // for a moment; 1500 leaked rights would be unmistakable.
        #expect(abs(after.total - before.total) <= 12, "before: \(before), after: \(after)")
    }
}

@Suite struct HostOptionsTests {
    @Test func optionsAreParsedAndTheRestIsReturned() throws {
        let parsed = try HostOptions.parse(["--rendezvous", "dev.x.1", "--pool", "4", "--fault", "no-hello"])
        #expect(parsed.options.rendezvousName == "dev.x.1")
        #expect(parsed.options.transport == .machRendezvous)
        #expect(parsed.options.poolSize == 4)
        #expect(parsed.rest == ["--fault", "no-hello"])
    }

    @Test func theGlobalIdFallbackNeedsNoRendezvous() throws {
        let parsed = try HostOptions.parse(["--surface-transport", "global-id"])
        #expect(parsed.options.transport == .globalID)
        #expect(parsed.options.poolSize == 3)
    }

    @Test func badOptionsAreRefused() {
        #expect(throws: HostOptions.ArgumentError.self) { try HostOptions.parse([]) }                       // no rendezvous
        #expect(throws: HostOptions.ArgumentError.self) { try HostOptions.parse(["--rendezvous"]) }
        #expect(throws: HostOptions.ArgumentError.self) { try HostOptions.parse(["--rendezvous", "x", "--pool", "2"]) }
        #expect(throws: HostOptions.ArgumentError.self) { try HostOptions.parse(["--rendezvous", "x", "--pool", "9"]) }
        #expect(throws: HostOptions.ArgumentError.self) { try HostOptions.parse(["--surface-transport", "smoke"]) }
        #expect(throws: HostOptions.ArgumentError.self) { try HostOptions.parse(["--rendezvous", String(repeating: "n", count: 128)]) }
    }
}
