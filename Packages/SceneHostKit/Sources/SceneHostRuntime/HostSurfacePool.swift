import Foundation
import IOSurface
import SceneHostProtocol

/// The host's pool of frame surfaces and the rule that keeps it from drawing into a surface the
/// client may be showing.
///
/// The client marks a surface it shows with `IOSurfaceIncrementUseCount`. Before drawing, the host
/// 1. skips the surface it published last (its frame event may still be on its way),
/// 2. skips a surface that is in use,
/// 3. writes "drawing" into the surface's frame-number attachment and THEN checks the use count
///    again. The client does the mirror image (mark in use, THEN read the attachment), so whatever
///    the timing, at least one side notices the other and backs off.
public final class HostSurfacePool {
    public let generation: Int
    public let width: Int
    public let height: Int
    public let surfaces: [SurfaceHandle]
    private var lastPublished: Int?
    private var cursor = 0

    public init?(generation: Int, width: Int, height: Int, count: Int, global: Bool, widthError: Int = 0) {
        var made: [SurfaceHandle] = []
        for _ in 0..<count {
            guard let surface = SceneSurface.make(width: width + widthError, height: height, global: global) else { return nil }
            made.append(SurfaceHandle(surface))
        }
        self.generation = generation
        self.width = width
        self.height = height
        self.surfaces = made
    }

    /// A surface that is safe to draw into, or nil when the client holds all the others.
    public func acquire() -> Int? {
        for step in 0..<surfaces.count {
            let index = (cursor + step) % surfaces.count
            if index == lastPublished { continue }
            let surface = surfaces[index].surface
            if IOSurfaceIsInUse(surface) { continue }
            SceneSurface.setFrameNumber(surface, SceneHostProtocolVersion.frameAttachmentDrawing)
            if IOSurfaceIsInUse(surface) { continue }
            cursor = (index + 1) % surfaces.count
            return index
        }
        return nil
    }

    /// Stamps the finished frame's number into the surface. Call before the `frame` event is sent.
    public func publish(index: Int, frame: Int64) {
        SceneSurface.setFrameNumber(surfaces[index].surface, frame)
        lastPublished = index
    }
}
