import IOSurface
import QuartzCore

/// A layer that shows the frames of a scene host. Shared by the agent and the viewer.
///
/// - Orientation: row 0 of the surface is the top row of the picture. `CALayer.contents` shows an
///   IOSurface that way in a layer that is not geometry-flipped, so nothing is turned.
/// - Colour: the host tags every surface sRGB; Core Animation converts to the display. The layer
///   is opaque, the alpha channel is ignored.
/// - Scale: the surface has a fixed pixel size chosen at load. The layer fills its bounds with
///   it; `fill` chooses between covering (cropping the longer axis, like a wallpaper) and
///   stretching.
/// - Reuse: the host never draws into a surface that is marked in use. The layer keeps the
///   surface it shows marked, and also the one it showed before, because the window server may
///   still be compositing that one when the contents change.
///
/// Use it from one thread (the main thread, like any layer).
public final class SceneSurfaceLayer: CALayer {
    public enum Fill {
        /// Fill the bounds and keep the aspect ratio; what does not fit is cropped evenly.
        case cover
        /// Fill the bounds exactly, changing the aspect ratio if it differs.
        case stretch
    }

    private var shown: IOSurfaceRef?
    private var shownBefore: IOSurfaceRef?

    /// True (the default): the surface shown before the current one stays marked in use too.
    /// False: only the one on display is marked, which leaves the host one more surface to draw
    /// into. A client switches to false when the pool is exhausted (`SceneHostStatistics
    /// .poolExhaustedSeconds`): with a pool of three, this layer's two marks and one more from
    /// outside (a screen capture holds the surface it captured until it sees another one) leave
    /// the host none, and then no new frame can ever arrive to end that state.
    public var keepsPreviousFrame = true {
        didSet {
            guard !keepsPreviousFrame, let shownBefore else { return }
            IOSurfaceDecrementUseCount(shownBefore)
            self.shownBefore = nil
        }
    }

    public var fill: Fill = .cover {
        didSet {
            contentsGravity = fill == .cover ? .resizeAspectFill : .resize
            for replica in replicas { replica.contentsGravity = contentsGravity }
        }
    }

    /// Increment 7 (the layout `span` of the agent): further layers that show the frames of this
    /// one, each in a window of its own, so that one host feeds several displays. A replica shows
    /// the same surface (nothing is copied) and takes no mark of its own: this layer's marks keep
    /// the surfaces it shows from being drawn into, for the replicas too. `contentsRect` is the
    /// part of the frame the replica shows (unit coordinates, as `CALayer.contentsRect`; the whole
    /// frame by default). A replica follows `show`, `clear` and `fill`; everything else about it
    /// (its frame, whether it is hidden) is its owner's.
    public private(set) var replicas: [CALayer] = []

    public func makeReplica(contentsRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> CALayer {
        let replica = CALayer()
        replica.isOpaque = true
        replica.masksToBounds = true
        replica.contentsGravity = contentsGravity
        replica.minificationFilter = .linear
        replica.magnificationFilter = .linear
        replica.backgroundColor = backgroundColor
        replica.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull(),
                           "contentsRect": NSNull(), "hidden": NSNull()]
        replica.contentsRect = contentsRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        replica.contents = contents
        CATransaction.commit()
        replicas.append(replica)
        return replica
    }

    /// The replica stops following this layer and shows nothing.
    public func removeReplica(_ replica: CALayer) {
        replicas.removeAll { $0 === replica }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        replica.contents = nil
        CATransaction.commit()
    }

    /// The number of the frame on display, or nil before the first one.
    public private(set) var frameNumber: Int64?

    public override init() {
        super.init()
        configure()
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isOpaque = true
        masksToBounds = true
        contentsGravity = .resizeAspectFill
        minificationFilter = .linear
        magnificationFilter = .linear
        backgroundColor = CGColor(gray: 0, alpha: 1)
        // A new frame replaces the old one at once; the implicit cross-fade would blend frames.
        actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
    }

    deinit {
        if let shown { IOSurfaceDecrementUseCount(shown) }
        if let shownBefore { IOSurfaceDecrementUseCount(shownBefore) }
    }

    /// Shows a frame. Call it from the frame handler of `SceneHostClient` (on the main queue).
    public func show(_ frame: SceneFrame) {
        show(surface: frame.surface, frameNumber: frame.number)
    }

    public func show(surface: IOSurfaceRef, frameNumber: Int64? = nil) {
        IOSurfaceIncrementUseCount(surface)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = surface
        for replica in replicas { replica.contents = surface }
        CATransaction.commit()
        if let shownBefore { IOSurfaceDecrementUseCount(shownBefore) }
        if keepsPreviousFrame {
            shownBefore = shown
        } else {
            if let shown { IOSurfaceDecrementUseCount(shown) }
            shownBefore = nil
        }
        shown = surface
        self.frameNumber = frameNumber
    }

    /// Stops showing anything and gives the surfaces back to the host.
    public func clear() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = nil
        for replica in replicas { replica.contents = nil }
        CATransaction.commit()
        if let shown { IOSurfaceDecrementUseCount(shown) }
        if let shownBefore { IOSurfaceDecrementUseCount(shownBefore) }
        shown = nil
        shownBefore = nil
        frameNumber = nil
    }
}
