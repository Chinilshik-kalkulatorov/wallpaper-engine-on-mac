import AgentCore
import AppKit
import CoreImage

/// A web wallpaper in the layout `span` (increment 7). Web pages are not stretched across the
/// displays: each display of the span shows the page at its own size, in a web view of its own.
/// This renderer holds one `WebRenderer` per display and is one renderer to the session, so that
/// the span stays one wallpaper (one playlist item, one set of properties and options). Only the
/// first display's page plays the wallpaper's sound; the others are always muted, so that it is
/// not heard several times. The pointer and the mouse button go to the page under them.
@MainActor
public final class SpanWebRenderer: WallpaperRenderer {
    public let kind = "web"
    /// One page per pane of the target, in the order of `RenderTarget.panes`.
    public let pages: [WebRenderer]
    private var target: RenderTarget
    /// The page that took the press that is still down.
    private var pressed: Int?

    public static let note = "web pages are not stretched across the displays (the layout span): each display shows the page at its own size"

    /// `make` builds the page of one pane from that pane's own target and whether it is muted.
    public init(target: RenderTarget, muted: Bool, make: (_ pane: Int, _ target: RenderTarget, _ muted: Bool) -> WebRenderer) {
        self.target = target
        let count = max(1, target.panes.count)
        pages = (0..<count).map { make($0, target.paneTarget($0), $0 == 0 ? muted : true) }
    }

    public var presentation: RendererPresentation { pages[0].presentation }

    public func ownPresentation(pane: Int) -> RendererPresentation? {
        pages.indices.contains(pane) ? pages[pane].presentation : nil
    }

    public func prepare() async throws -> RendererLoadResult {
        var notes: [String] = []
        for page in pages {
            do {
                let result = try await page.prepare()
                for note in result.notes where !notes.contains(note) { notes.append(note) }
            } catch {
                for other in pages { other.teardown() }
                throw error
            }
        }
        notes.append(Self.note)
        return RendererLoadResult(notes: notes)
    }

    public func pause(keepPicture: Bool) { for page in pages { page.pause(keepPicture: keepPicture) } }
    public func resume() { for page in pages { page.resume() } }
    public var isAdvancing: Bool { pages.allSatisfy(\.isAdvancing) }
    public var position: Double { pages[0].position }
    public var loopCount: Int { pages[0].loopCount }

    public func applyProperties(changed: PropertyPayload, all: PropertyPayload) async throws {
        for page in pages { try await page.applyProperties(changed: changed, all: all) }
    }

    /// Only the first page has the wallpaper's sound.
    public func setMuted(_ muted: Bool) async throws -> MuteOutcome {
        try await pages[0].setMuted(muted)
    }

    /// The first page is silenced apart from its sound switch, as a page of its own is; the
    /// others are muted anyway.
    public var silencesApart: Bool { true }

    public func setSilenced(_ silenced: Bool) async throws {
        try await pages[0].setSilenced(silenced)
    }

    public var optionSupport: OptionSupport { pages[0].optionSupport }

    public func setOptions(_ options: PlaybackOptions, changed: [String]) async throws -> OptionOutcome {
        var outcome = OptionOutcome()
        for page in pages {
            let one = try await page.setOptions(options, changed: changed)
            outcome.needsRebuild = outcome.needsRebuild || one.needsRebuild
            for note in one.notes where !outcome.notes.contains(note) { outcome.notes.append(note) }
        }
        return outcome
    }

    public var wantsPointer: Bool { pages.contains(where: \.wantsPointer) }

    /// `point` is in the bounding box: it goes to the page of the display under it, in that
    /// page's own coordinates.
    public func pointerMoved(to point: CGPoint) {
        guard let place = SpanGeometry.pane(at: (point.x, point.y), in: target.panes.map(\.frame)), pages.indices.contains(place.index) else { return }
        pages[place.index].pointerMoved(to: CGPoint(x: place.x, y: place.y))
    }

    public var takesClicks: Bool { pages.contains(where: \.takesClicks) }

    /// A press goes to the page under it; its release (or cancellation) to the same page, at the
    /// nearest place of that page's display.
    public func pointerButton(_ phase: PointerButtonPhase, at point: CGPoint) -> Bool {
        let frames = target.panes.map(\.frame)
        if phase == .down {
            guard let place = SpanGeometry.pane(at: (point.x, point.y), in: frames), pages.indices.contains(place.index) else { return false }
            let taken = pages[place.index].pointerButton(.down, at: CGPoint(x: place.x, y: place.y))
            pressed = taken ? place.index : nil
            return taken
        }
        guard let index = pressed, pages.indices.contains(index), frames.indices.contains(index) else { return false }
        pressed = nil
        let frame = frames[index]
        let x = min(max(point.x - frame.x, 0), frame.width), y = min(max(point.y - frame.y, 0), frame.height)
        return pages[index].pointerButton(phase, at: CGPoint(x: x, y: y))
    }

    public var status: RendererStatus {
        var status = pages[0].status
        if let failure { status.health = "failed"; status.failure = failure }
        status.processes = pages.flatMap { $0.status.processes }
        if !status.notes.contains(Self.note) { status.notes.append(Self.note) }
        return status
    }

    public func refreshStatus(limit: TimeInterval) async {
        for page in pages { await page.refreshStatus(limit: limit) }
    }

    public var failure: String? {
        for (index, page) in pages.enumerated() {
            if let failure = page.failure { return pages.count > 1 ? "the page of display \(index + 1) of the span: \(failure)" : failure }
        }
        return nil
    }

    public func checkHealth() async {
        for page in pages { await page.checkHealth() }
    }

    public func setFailureHandler(_ handler: @escaping @MainActor () -> Void) {
        for page in pages { page.setFailureHandler(handler) }
    }

    public func shedHeldLoad(reason: String) -> Bool {
        pages.map { $0.shedHeldLoad(reason: reason) }.allSatisfy { $0 }
    }

    public var readsAudio: Bool { pages.contains(where: \.readsAudio) }
    public func deliverAudio(_ values: [Float]) { for page in pages { page.deliverAudio(values) } }
    public func setAudioChangeHandler(_ handler: @escaping @MainActor () -> Void) {
        for page in pages { page.setAudioChangeHandler(handler) }
    }

    public var contentFilters: [CIFilter] { pages[0].contentFilters }
    public func setContentFiltersHandler(_ handler: @escaping @MainActor () -> Void) { pages[0].setContentFiltersHandler(handler) }

    public func targetChanged(_ target: RenderTarget) {
        self.target = target
        for (index, page) in pages.enumerated() { page.targetChanged(target.paneTarget(index)) }
    }

    public func teardown() {
        for page in pages { page.teardown() }
    }
}
