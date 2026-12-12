import AppKit
import DriftglassCore
import QuartzCore

// 1.1.0: «Зимняя», our own drawn snow and frost (docs/02-architecture.md, "Increment 12
// contract"; the UI research v110-ui, section 5). Nothing of Wallpaper Engine's skin is used:
// every picture is drawn here, procedurally, from one fixed seed, so it is the same at every
// launch and in the self-test.
//
// The cost is bounded by construction: the frost is drawn once per size (a band of 140 pt and two
// corners, as 8-bit masks, never one bitmap of the whole window); the falling snow is at most 60
// layers with three small prerendered pictures, animated by the render server at no more than 30
// frames a second, with no timer, display link or drawing per frame in this process. It holds
// still while the window is not seen, and stays still under «Уменьшение движения», in the
// energy-saving mode and with «Падающий снег» off.

/// A small seeded generator (SplitMix64), so the frost and the flakes are the same every time.
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    /// A number in `range`.
    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }

    mutating func integer(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
}

/// The procedural drawings of the winter skin.
enum WinterArt {
    static let seed: UInt64 = 0x5EED
    static let bandHeight: CGFloat = 140
    static let cornerSize: CGFloat = 220

    /// A six-fold crystal: six arms, each with two or three pairs of side branches at 60°.
    static func crystal(in context: CGContext, centre: CGPoint, radius: CGFloat, lineWidth: CGFloat, branches: Int) {
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3
            let tip = CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius)
            context.move(to: centre)
            context.addLine(to: tip)
            for branch in 1...branches {
                let along = CGFloat(branch) / CGFloat(branches + 1)
                let base = CGPoint(x: centre.x + cos(angle) * radius * along, y: centre.y + sin(angle) * radius * along)
                let length = radius * (1 - along) * 0.55
                for side in [-1.0, 1.0] as [CGFloat] {
                    let branchAngle = angle + side * .pi / 3
                    context.move(to: base)
                    context.addLine(to: CGPoint(x: base.x + cos(branchAngle) * length, y: base.y + sin(branchAngle) * length))
                }
            }
        }
        context.strokePath()
    }

    /// A fern dendrite of frost: a stroke that splits at ±35° to ±55° and shrinks by 0.62 a step.
    static func fern(in context: CGContext, from start: CGPoint, angle: CGFloat, length: CGFloat, depth: Int, random: inout SplitMix64) {
        guard depth > 0, length > 1.5 else { return }
        let end = CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        context.setLineWidth(max(0.6, CGFloat(depth) * 0.35))
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
        let spread = CGFloat(random.uniform(35...55)) * .pi / 180
        fern(in: context, from: end, angle: angle - spread, length: length * 0.62, depth: depth - 1, random: &random)
        fern(in: context, from: end, angle: angle + spread, length: length * 0.62, depth: depth - 1, random: &random)
        // The main stem goes on a little further.
        fern(in: context, from: end, angle: angle + CGFloat(random.uniform(-0.15...0.15)), length: length * 0.62, depth: depth - 2, random: &random)
    }

    /// An 8-bit coverage mask (white: frost shows), drawn by `draw` at `scale` pixels a point.
    static func mask(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        draw(context)
        return context.makeImage()
    }

    /// The band under the top edge: a white wash fading downwards, 9 to 14 crystals, a rime line.
    static func band(width: CGFloat, scale: CGFloat) -> CGImage? {
        let size = CGSize(width: width, height: bandHeight)
        return mask(size: size, scale: scale) { context in
            var random = SplitMix64(seed: seed)
            // The wash: 0.14 at the top edge, nothing at the bottom of the band.
            let space = CGColorSpaceCreateDeviceGray()
            if let gradient = CGGradient(colorsSpace: space, colors: [CGColor(gray: 0.14, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bandHeight), end: CGPoint(x: 0, y: 0), options: [])
            }
            let count = random.integer(9...14)
            for index in 0..<count {
                let slot = width / CGFloat(count)
                let x = slot * (CGFloat(index) + CGFloat(random.uniform(0.2...0.8)))
                let y = CGFloat(random.uniform(Double(bandHeight * 0.35)...Double(bandHeight - 10)))
                let radius = CGFloat(random.uniform(8...34))
                context.setStrokeColor(gray: CGFloat(random.uniform(0.10...0.28)), alpha: 1)
                crystal(in: context, centre: CGPoint(x: x, y: y), radius: radius, lineWidth: CGFloat(random.uniform(1...1.5)), branches: random.integer(2...3))
            }
        }
    }

    /// One corner of frost: dendrites growing from the corner, clipped to a quarter circle with a
    /// radial fade. Drawn for the top-left corner; the top-right one is its mirror.
    static func corner(scale: CGFloat) -> CGImage? {
        let size = CGSize(width: cornerSize, height: cornerSize)
        return mask(size: size, scale: scale) { context in
            var random = SplitMix64(seed: seed &+ 1)
            let origin = CGPoint(x: 0, y: cornerSize)
            context.saveGState()
            context.addArc(center: origin, radius: cornerSize, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
            context.addLine(to: origin)
            context.closePath()
            context.clip()
            for stem in 0..<7 {
                let angle = -CGFloat.pi / 2 + CGFloat(stem) * (.pi / 2) / 6 + CGFloat(random.uniform(-0.08...0.08))
                context.setStrokeColor(gray: CGFloat(random.uniform(0.06...0.16)), alpha: 1)
                fern(in: context, from: origin, angle: angle, length: CGFloat(random.uniform(40...70)), depth: 5, random: &random)
            }
            context.restoreGState()
            // The radial fade: what is far from the corner thins out.
            context.setBlendMode(.multiply)
            let space = CGColorSpaceCreateDeviceGray()
            if let gradient = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0.2, 1]) {
                context.drawRadialGradient(gradient, startCenter: origin, startRadius: 0, endCenter: origin, endRadius: cornerSize, options: [])
            }
        }
    }

    /// The three pictures of the falling flakes (a small dot, a large soft dot, a crystal), each at
    /// most 24 by 24 pixels.
    static func flakeImages() -> [CGImage] {
        func make(_ pixels: Int, _ draw: (CGContext, CGFloat) -> Void) -> CGImage? {
            guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            draw(context, CGFloat(pixels))
            return context.makeImage()
        }
        let small = make(8) { context, side in
            context.setFillColor(red: 0.93, green: 0.97, blue: 1, alpha: 1)
            context.fillEllipse(in: CGRect(x: 1, y: 1, width: side - 2, height: side - 2))
        }
        let soft = make(16) { context, side in
            let space = CGColorSpaceCreateDeviceRGB()
            if let gradient = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.95, green: 0.98, blue: 1, alpha: 1), CGColor(red: 0.95, green: 0.98, blue: 1, alpha: 0)] as CFArray,
                                         locations: [0.35, 1]) {
                let centre = CGPoint(x: side / 2, y: side / 2)
                context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: side / 2, options: [])
            }
        }
        let star = make(24) { context, side in
            context.setStrokeColor(red: 0.95, green: 0.98, blue: 1, alpha: 1)
            crystal(in: context, centre: CGPoint(x: side / 2, y: side / 2), radius: side / 2 - 1.5, lineWidth: 1.4, branches: 2)
        }
        return [small, soft, star].compactMap { $0 }
    }

    /// One flake of the falling snow: where it starts, how it falls and sways.
    struct Flake {
        var image: Int
        var size: CGFloat
        var x: CGFloat
        var phase: Double
        var speed: CGFloat
        var sway: CGFloat
        var period: Double
        var opacity: Float
        var spin: CGFloat
    }

    /// The flakes for an area: 60 at full size, about 35 at the minimum window size.
    static func flakes(for size: CGSize) -> [Flake] {
        let count = min(maximumFlakes, max(0, Int(size.width * size.height / 22000)))
        var random = SplitMix64(seed: seed &+ 2)
        return (0..<count).map { _ in
            let crystal = random.uniform(0...1) < 0.2
            return Flake(image: crystal ? 2 : random.integer(0...1), size: CGFloat(crystal ? random.uniform(10...16) : random.uniform(2...7)),
                         x: CGFloat(random.uniform(0...Double(max(1, size.width)))), phase: random.uniform(0...1),
                         speed: CGFloat(random.uniform(18...42)), sway: CGFloat(random.uniform(6...18)), period: random.uniform(3...6),
                         opacity: Float(random.uniform(0.35...0.85)), spin: crystal ? CGFloat(random.uniform(20...40)) : 0)
        }
    }

    static let maximumFlakes = 60
    static let maximumFrameRate: Float = 30
}

/// The backdrop of the winter skin: the first subview of the window's content, below every
/// control, taking no clicks. The gradient, the frost band, the corners and the rime at the
/// bottom are drawn in `draw(_:)`; the falling flakes are layers of its own.
@MainActor
final class WinterBackdropView: NSView {
    /// False for the self-test: the flakes are drawn still, nothing animates.
    var live = true
    var snowfall = true { didSet { refreshSnow() } }
    /// Test hooks in place of the system's own states (nil: ask the system).
    var reduceMotionHook: Bool? { didSet { refreshSnow() } }
    var lowPowerHook: Bool? { didSet { refreshSnow() } }
    /// The window is seen (its occlusion state, not miniaturized, the application not hidden, the
    /// displays awake).
    private(set) var seen = true

    private var bandImage: CGImage?
    private var cornerImage: CGImage?
    private var drawnFor: (size: CGSize, scale: CGFloat)?
    private var redrawPending = false
    private let snowLayer = CALayer()
    private var flakeImages: [CGImage] = []
    private var snowBuiltFor: CGSize?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        snowLayer.masksToBounds = true
        layer?.addSublayer(snowLayer)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(systemChanged(_:)), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(systemChanged(_:)), name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { true }

    var reduceMotion: Bool { reduceMotionHook ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var lowPower: Bool { lowPowerHook ?? ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// The flakes move: a live window, «Падающий снег» on, no reduced motion, no energy saving.
    var animates: Bool { live && snowfall && !reduceMotion && !lowPower && !isHidden }

    @objc private func systemChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.refreshSnow() }
    }

    // MARK: - The still parts

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// The frost pictures are drawn again for a new size: at once off screen, 0.25 s after the
    /// last change of size on screen.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        snowLayer.frame = bounds
        if live {
            guard !redrawPending else { return }
            redrawPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.redrawPending = false
                    self.makeFrost()
                    self.refreshSnow()
                    self.needsDisplay = true
                }
            }
        } else {
            makeFrost()
        }
    }

    private func makeFrost() {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if let drawnFor, drawnFor.size == size, drawnFor.scale == scale { return }
        bandImage = WinterArt.band(width: size.width, scale: scale)
        cornerImage = WinterArt.corner(scale: scale)
        drawnFor = (size, scale)
    }

    /// The bytes the frost pictures hold (the budget: 3.5 MB).
    var frostBytes: Int {
        [bandImage, cornerImage].compactMap { $0 }.reduce(0) { $0 + $1.bytesPerRow * $1.height }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if drawnFor == nil || drawnFor?.size != bounds.size, !live { makeFrost() }
        if drawnFor == nil { makeFrost() }
        // The gradient, top to bottom.
        let space = CGColorSpaceCreateDeviceRGB()
        if let gradient = CGGradient(colorsSpace: space, colors: [Palette.winterTop.cgColor, Palette.winterBottom.cgColor] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.maxY), end: CGPoint(x: 0, y: 0), options: [])
        }
        let frost = Palette.frost.cgColor
        // The band at the top.
        if let bandImage {
            let rect = CGRect(x: 0, y: bounds.maxY - WinterArt.bandHeight, width: bounds.width, height: WinterArt.bandHeight)
            context.saveGState()
            context.clip(to: rect, mask: bandImage)
            context.setFillColor(frost)
            context.fill(rect)
            context.restoreGState()
        }
        // The corners: top left, and its mirror top right.
        if let cornerImage {
            let side = WinterArt.cornerSize
            let left = CGRect(x: 0, y: bounds.maxY - side, width: side, height: side)
            context.saveGState()
            context.clip(to: left, mask: cornerImage)
            context.setFillColor(frost)
            context.fill(left)
            context.restoreGState()
            context.saveGState()
            context.translateBy(x: bounds.maxX, y: 0)
            context.scaleBy(x: -1, y: 1)
            context.clip(to: left, mask: cornerImage)
            context.setFillColor(frost)
            context.fill(left)
            context.restoreGState()
        }
        // The rime along the bottom edge.
        if let rime = CGGradient(colorsSpace: space, colors: [Palette.frost.withAlphaComponent(0.06).cgColor, Palette.frost.withAlphaComponent(0).cgColor] as CFArray,
                                 locations: [0, 1]) {
            context.drawLinearGradient(rime, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 24), options: [])
        }
        // Still flakes when nothing animates (the self-test, reduced motion, energy saving, off).
        if !animates { drawStillFlakes(context) }
    }

    private func drawStillFlakes(_ context: CGContext) {
        if flakeImages.isEmpty { flakeImages = WinterArt.flakeImages() }
        guard !flakeImages.isEmpty else { return }
        var random = SplitMix64(seed: WinterArt.seed &+ 3)
        for flake in WinterArt.flakes(for: bounds.size) {
            let y = CGFloat(random.uniform(0...Double(bounds.height)))
            let rect = CGRect(x: flake.x - flake.size / 2, y: y - flake.size / 2, width: flake.size, height: flake.size)
            context.saveGState()
            context.setAlpha(CGFloat(flake.opacity))
            context.draw(flakeImages[min(flake.image, flakeImages.count - 1)], in: rect)
            context.restoreGState()
        }
    }

    // MARK: - The falling snow

    /// The flake layers now (the budget: at most 60).
    var flakeLayers: [CALayer] { snowLayer.sublayers ?? [] }
    /// The speed of the snow (0 while paused).
    var snowSpeed: Float { snowLayer.speed }

    /// Builds the flakes, removes them, or holds them still, as the states say.
    func refreshSnow() {
        guard animates else {
            removeFlakes()
            needsDisplay = true
            return
        }
        if snowBuiltFor != bounds.size || flakeLayers.isEmpty { buildFlakes() }
        if seen { resumeSnow() } else { pauseSnow() }
        needsDisplay = true
    }

    private func removeFlakes() {
        snowLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        snowBuiltFor = nil
    }

    /// Builds the flakes at once, whatever the window does (the self-test's budget check).
    func buildFlakesForTest() {
        buildFlakes()
    }

    private func buildFlakes() {
        removeFlakes()
        if flakeImages.isEmpty { flakeImages = WinterArt.flakeImages() }
        guard !flakeImages.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        snowLayer.frame = bounds
        let height = bounds.height
        let range = CAFrameRateRange(minimum: 10, maximum: WinterArt.maximumFrameRate, preferred: WinterArt.maximumFrameRate)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for flake in WinterArt.flakes(for: bounds.size) {
            let layer = CALayer()
            layer.contents = flakeImages[min(flake.image, flakeImages.count - 1)]
            layer.bounds = CGRect(x: 0, y: 0, width: flake.size, height: flake.size)
            layer.position = CGPoint(x: flake.x, y: height + flake.size)
            layer.opacity = flake.opacity
            let duration = Double((height + 2 * flake.size) / flake.speed)
            let fall = CABasicAnimation(keyPath: "position.y")
            fall.fromValue = height + flake.size
            fall.toValue = -flake.size
            fall.duration = duration
            fall.repeatCount = .infinity
            fall.timeOffset = flake.phase * duration
            fall.preferredFrameRateRange = range
            layer.add(fall, forKey: "fall")
            let sway = CAKeyframeAnimation(keyPath: "position.x")
            sway.values = [flake.x - flake.sway, flake.x + flake.sway]
            sway.duration = flake.period / 2
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            sway.timeOffset = flake.phase * flake.period
            sway.preferredFrameRateRange = range
            layer.add(sway, forKey: "sway")
            if flake.spin > 0 {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = 2 * Double.pi
                spin.duration = Double(360 / flake.spin)
                spin.repeatCount = .infinity
                spin.preferredFrameRateRange = range
                layer.add(spin, forKey: "spin")
            }
            snowLayer.addSublayer(layer)
        }
        CATransaction.commit()
        snowBuiltFor = bounds.size
    }

    /// The window is seen or not: the snow holds still while it is not.
    func setSeen(_ value: Bool) {
        guard seen != value else { return }
        seen = value
        if animates { if value { resumeSnow() } else { pauseSnow() } }
    }

    /// The standard pause of a layer tree: speed 0 at the current time.
    private func pauseSnow() {
        guard snowLayer.speed != 0 else { return }
        let paused = snowLayer.convertTime(CACurrentMediaTime(), from: nil)
        snowLayer.speed = 0
        snowLayer.timeOffset = paused
    }

    private func resumeSnow() {
        guard snowLayer.speed == 0 else { return }
        let paused = snowLayer.timeOffset
        snowLayer.speed = 1
        snowLayer.timeOffset = 0
        snowLayer.beginTime = 0
        snowLayer.beginTime = snowLayer.convertTime(CACurrentMediaTime(), from: nil) - paused
    }

    /// Every animation of the flakes, for the budget check.
    var flakeAnimations: [CAAnimation] {
        flakeLayers.flatMap { layer in (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) } }
    }
}

/// The snow cap of a tab or a panel's top edge: a drift whose height follows a seeded sum of three
/// sines, and for the selected tab two or three icicles.
@MainActor
enum SnowCap {
    /// Draws a drift along the top edge of `rect` (in a non-flipped view), `height` points high at
    /// most, and icicles hanging below the edge when `icicles` is more than 0.
    static func draw(over rect: NSRect, height: CGFloat, seed: UInt64, icicles: Int) {
        guard rect.width > 12 else { return }
        var random = SplitMix64(seed: seed)
        let amplitudes = (0..<3).map { _ in CGFloat(random.uniform(0.6...1.6)) }
        let frequencies = (0..<3).map { _ in CGFloat(random.uniform(1...3.5)) }
        let phases = (0..<3).map { _ in CGFloat(random.uniform(0...(2 * Double.pi))) }
        let left = rect.minX + 6, right = rect.maxX - 6
        let base = rect.maxY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: left, y: base))
        let steps = max(8, Int((right - left) / 4))
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            var wave: CGFloat = 0
            for index in 0..<3 { wave += amplitudes[index] * sin(t * frequencies[index] * 2 * .pi + phases[index]) }
            // Low at both ends, highest in the middle.
            let envelope = sin(t * .pi)
            let lift = max(1, (height * 0.62 + wave) * envelope)
            path.line(to: NSPoint(x: left + (right - left) * t, y: base + min(height, lift)))
        }
        path.line(to: NSPoint(x: right, y: base))
        path.close()
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.set()
        Palette.snowCap.setFill()
        path.fill()
        // Icicles below the edge.
        for index in 0..<icicles {
            let x = left + (right - left) * CGFloat(index + 1) / CGFloat(icicles + 1) + CGFloat(random.uniform(-4...4))
            let length = CGFloat(random.uniform(3...7))
            let icicle = NSBezierPath()
            icicle.move(to: NSPoint(x: x - 2, y: base))
            icicle.line(to: NSPoint(x: x + 2, y: base))
            icicle.line(to: NSPoint(x: x, y: base - length))
            icicle.close()
            icicle.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A stable seed from a title.
    static func seed(_ title: String) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in title.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }
}
