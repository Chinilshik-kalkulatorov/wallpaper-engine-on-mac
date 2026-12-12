import CoreGraphics
import Foundation

// Increment 7 (contract "Increment 7 contract: the screensaver and the displays"), the window
// side: what the agent reports about the arrangement of the displays (capability `layout`) and
// about its own screensaver (capability `screensaver`), the requests that change them, the
// geometry of the drawing in «Мониторы», and what the two sheets show.

// MARK: - What the agent reports

/// A display's place in the global arrangement, in points (`state.displays[].frame`).
///
/// The window reads it in AppKit's global coordinates, the ones of `NSScreen.frame` (the agent
/// places its windows with them): the origin is the lower-left corner of the main display and y
/// grows upward, so a display above the main one has `y` equal to the main display's height and
/// one to its left a negative `x`.
public struct DisplayFrame: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    /// Four finite numbers, a size above zero, nothing beyond a million points; else nil.
    static func parse(_ raw: Any?) -> DisplayFrame? {
        guard let object = raw as? [String: Any],
              let x = Lenient.double(object["x"]), let y = Lenient.double(object["y"]),
              let width = Lenient.double(object["width"]), let height = Lenient.double(object["height"]),
              width > 0, height > 0, [x, y, width, height].allSatisfy({ abs($0) < 1_000_000 }) else { return nil }
        return DisplayFrame(x: x, y: y, width: width, height: height)
    }
}

/// The size of a display in pixels (`state.displays[].pixels`).
public struct PixelSize: Sendable, Equatable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    static func parse(_ raw: Any?) -> PixelSize? {
        guard let object = raw as? [String: Any], let width = Lenient.int(object["width"]), let height = Lenient.int(object["height"]),
              (1...100_000).contains(width), (1...100_000).contains(height) else { return nil }
        return PixelSize(width: Int(width), height: Int(height))
    }
}

/// How the displays share wallpapers (`set-layout`, `state.layout`).
public enum DisplayLayout: String, Sendable, CaseIterable, Equatable {
    /// Each display its own wallpaper or playlist (the default, the behaviour before increment 7).
    case separate
    /// One wallpaper or playlist on every display, each drawing its own copy.
    case clone
    /// One wallpaper stretched across the bounding box of all displays; each shows its part.
    case span
}

/// `state.screensaver` (capability `screensaver`).
public struct ScreensaverStatus: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// Each display's own wallpaper.
        case current
        /// One wallpaper on every display: the `path` of the object the agent reports.
        case item(path: String)
    }

    public var enabled: Bool?
    public var idleMinutes: Int?
    /// nil when the agent reports none, or a source this version cannot read.
    public var source: Source?
    public var respectMedia: Bool?
    public var active: Bool
    /// Seconds without input, as the agent reads them.
    public var idleSeconds: Double?
    /// Seconds until it starts; absent while it cannot start.
    public var startsIn: Double?
    /// Why it would not start now (`disabled`, `locked`, `display-asleep`, `system-screen-saver`,
    /// `media`, `battery`, `no-wallpaper`, or a word of a later agent); nil when nothing blocks.
    public var blockedBy: String?
    /// Beyond the contract (the agent of increment 7 reports it): after an end that was not
    /// input (a stop, a failure, a display change) it starts again only after the next input and
    /// a new run of `idleMinutes`; nil from an agent that does not say.
    public var waitsForInput: Bool?
    /// Beyond the contract: with `blockedBy` `media`, the programs that keep the display awake
    /// (a player, a browser, or `caffeinate`, which the agent cannot tell from a video).
    public var mediaHeldBy: [String] = []
    /// Round 3 (capability `screensaver-displays`): the displays with a source of their own, by
    /// UUID («Настраивается отдельно»); empty while every display follows `source`.
    public var displays: [String: Source] = [:]

    public static let minutesRange = 1...120
    public static let defaultMinutes = 10

    public init(enabled: Bool? = nil, idleMinutes: Int? = nil, source: Source? = nil, respectMedia: Bool? = nil, active: Bool = false,
                idleSeconds: Double? = nil, startsIn: Double? = nil, blockedBy: String? = nil) {
        self.enabled = enabled
        self.idleMinutes = idleMinutes
        self.source = source
        self.respectMedia = respectMedia
        self.active = active
        self.idleSeconds = idleSeconds
        self.startsIn = startsIn
        self.blockedBy = blockedBy
    }

    static func parse(_ raw: Any?) -> ScreensaverStatus? {
        guard let object = raw as? [String: Any] else { return nil }
        var status = ScreensaverStatus()
        status.enabled = Lenient.bool(object["enabled"])
        status.idleMinutes = Lenient.int(object["idleMinutes"]).flatMap { minutesRange.contains(Int(clamping: $0)) ? Int($0) : nil }
        if let word = object["source"] as? String, word == "current" {
            status.source = .current
        } else if let item = object["source"] as? [String: Any], let path = item["path"] as? String, path.hasPrefix("/") {
            status.source = .item(path: path)
        }
        status.respectMedia = Lenient.bool(object["respectMedia"])
        status.active = Lenient.bool(object["active"]) ?? false
        func seconds(_ key: String) -> Double? { Lenient.double(object[key]).flatMap { $0 >= 0 && $0 < 1e9 ? $0 : nil } }
        status.idleSeconds = seconds("idleSeconds")
        status.startsIn = seconds("startsIn")
        status.blockedBy = (object["blockedBy"] as? String).map { DisplayText.clean($0, limit: 40) }.flatMap { $0.isEmpty ? nil : $0 }
        status.waitsForInput = Lenient.bool(object["waitsForInput"])
        status.mediaHeldBy = (object["mediaHeldBy"] as? [Any] ?? []).prefix(6).compactMap { ($0 as? String).map { DisplayText.clean($0, limit: 60) } }.filter { !$0.isEmpty }
        for (uuid, raw) in (object["displays"] as? [String: Any] ?? [:]).prefix(32) {
            if let word = raw as? String, word == "current" {
                status.displays[uuid] = .current
            } else if let item = raw as? [String: Any], let path = item["path"] as? String, path.hasPrefix("/") {
                status.displays[uuid] = .item(path: path)
            }
        }
        return status
    }
}

/// One change of the screensaver's settings, made by a control of «Заставка».
extension ScreensaverStatus {
    /// The `blockedBy` values the agent refuses `screensaver start` for (its
    /// `ScreensaverBlock.blocksRequest`): nobody could see it behind the lock, on a sleeping
    /// display or behind the system's screen saver, and with nothing to show there is nothing to
    /// start. `disabled`, `media` and `battery` only keep it from starting by itself.
    public static let blocksRequest: Set<String> = ["locked", "display-asleep", "system-screen-saver", "no-wallpaper"]
}

/// What the words of the state need besides `state.screensaver`: which power rule holds the
/// wallpapers now (the agent reports both rules as `blockedBy` `battery`; the displays' pause
/// reasons say which one it is).
public struct ScreensaverContext: Sendable, Equatable {
    /// The pause reasons of every display together (`battery`, `low-power`, …).
    public var pauseReasons: Set<String>

    public init(pauseReasons: Set<String> = []) {
        self.pauseReasons = pauseReasons
    }
}

public enum ScreensaverChange: Sendable, Equatable {
    case enabled(Bool)
    case idleMinutes(Int)
    case respectMedia(Bool)
    /// nil: «Текущие обои» (each display's own); a library key: that wallpaper on every display.
    case source(itemID: String?)
    /// Round 3 (capability `screensaver-displays`): the source of one display, by its UUID: a
    /// library key, `nil` for its own wallpaper; `follow` takes its own source away (it shows the
    /// common source again).
    case displaySource(uuid: String, itemID: String?, follow: Bool)
}

extension AgentRequest {
    /// `{"request":"set-layout","layout":…}` (capability `layout`).
    public static func setLayout(_ layout: DisplayLayout) throws -> AgentRequest {
        try AgentRequest(name: "set-layout", fields: ["layout": layout.rawValue])
    }

    /// `{"request":"set-screensaver","screensaver":{…}}` with the names that change (capability
    /// `screensaver`).
    public static func setScreensaver(_ fields: [String: Any]) throws -> AgentRequest {
        try AgentRequest(name: "set-screensaver", fields: ["screensaver": fields])
    }

    /// `{"request":"screensaver","action":"start"}` («Показать сейчас») or `stop`.
    public static func screensaver(start: Bool) throws -> AgentRequest {
        try AgentRequest(name: "screensaver", fields: ["action": start ? "start" : "stop"])
    }
}

// MARK: - The drawing of «Мониторы»

/// The arrangement of the displays drawn to scale into a rectangle.
public enum DisplayArrangement {
    public struct Placed: Sendable, Equatable {
        public let id: UInt32
        /// In the coordinates of the drawing: origin at its lower-left corner, y upward (a view
        /// that is not flipped).
        public let rect: CGRect
    }

    /// Where each display is drawn in a drawing of `size`, with `margin` free on every side.
    /// When every display reports its `frame` the drawing is to scale and keeps the arrangement
    /// (`positionsKnown`); otherwise the displays stand in a row in the agent's order, each as
    /// large as its size in points says (a display without one as 16:10).
    public static func place(_ displays: [DisplayInfo], in size: CGSize, margin: CGFloat = 16) -> (placed: [Placed], positionsKnown: Bool) {
        guard !displays.isEmpty, size.width > 2 * margin, size.height > 2 * margin else { return ([], false) }
        let (frames, known) = frames(displays)
        let box = frames.dropFirst().reduce(frames[0]) { $0.union($1) }
        let scale = min((size.width - 2 * margin) / box.width, (size.height - 2 * margin) / box.height)
        // The whole arrangement in the middle of the drawing.
        let originX = (size.width - box.width * scale) / 2
        let originY = (size.height - box.height * scale) / 2
        let placed = zip(displays, frames).map { display, frame in
            Placed(id: display.id, rect: CGRect(x: originX + (frame.minX - box.minX) * scale, y: originY + (frame.minY - box.minY) * scale,
                                                width: frame.width * scale, height: frame.height * scale))
        }
        return (placed, known)
    }

    /// The heights the drawing of «Мониторы» may take.
    public static let drawingHeights: ClosedRange<CGFloat> = 170...300

    /// How tall the drawing is at `width`: as tall as the arrangement's proportions need to
    /// fill the width, within `drawingHeights` (a tall arrangement, displays stacked, gets
    /// the most room; one display or a wide row the least that still shows them well).
    public static func drawingHeight(_ displays: [DisplayInfo], width: CGFloat, margin: CGFloat = 16) -> CGFloat {
        guard !displays.isEmpty, width > 2 * margin else { return drawingHeights.lowerBound }
        let (frames, _) = frames(displays)
        let box = frames.dropFirst().reduce(frames[0]) { $0.union($1) }
        guard box.width > 0 else { return drawingHeights.lowerBound }
        let wanted = ((width - 2 * margin) * box.height / box.width + 2 * margin).rounded()
        return min(drawingHeights.upperBound, max(drawingHeights.lowerBound, wanted))
    }

    /// The displays' rectangles in points: their frames when every display reports one, else a row.
    private static func frames(_ displays: [DisplayInfo]) -> (frames: [CGRect], known: Bool) {
        let known = displays.allSatisfy { $0.frame != nil }
        var frames: [CGRect] = []
        if known {
            frames = displays.compactMap(\.frame).map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        } else {
            var x: CGFloat = 0
            let gap: CGFloat = 40
            for display in displays {
                let width = CGFloat(display.pointWidth.flatMap { $0 > 0 ? $0 : nil } ?? 1600)
                let height = CGFloat(display.pointHeight.flatMap { $0 > 0 ? $0 : nil } ?? Int(width * 10 / 16))
                frames.append(CGRect(x: x, y: 0, width: width, height: height))
                x += width + gap
            }
        }
        return (frames, known)
    }

    /// The display drawn under a point of the drawing; the last one drawn wins where two
    /// overlap (it is drawn on top).
    public static func display(at point: CGPoint, in placed: [Placed]) -> UInt32? {
        placed.last { $0.rect.contains(point) }?.id
    }
}

// MARK: - What the sheets show

/// A choice of the pop-up of «Мониторы»: a wallpaper or a playlist of the library.
public enum MonitorChoice: Sendable, Equatable, Hashable {
    case wallpaper(id: String)
    case playlist(name: String)
}

/// The sheet «Мониторы».
public struct MonitorsView: Equatable, Sendable {
    /// Why nothing can be done (no agent); nil while the agent answers.
    public var reason: String?
    public var displays: [DisplayInfo] = []
    /// Every display reports its place: the drawing is to scale.
    public var positionsKnown = false
    /// Below the drawing: one display, or an agent that does not say where its displays are.
    public var arrangementNote: String?
    /// The layout in force; nil when the agent does not report it.
    public var layout: DisplayLayout?
    /// The agent lists `layout`: the three choices are shown.
    public var layoutOffered = false
    /// Why the three choices are absent, when they are (written out in their place).
    public var layoutReason: String?
    /// One display: the layouts matter with two or more (the contract asks for this line).
    public var singleDisplayNote: String?
    /// Two or more displays: the numbers of the drawing with the displays' names.
    public var legend: String?
    /// Playlists first (for an agent that lists `playlist`), then wallpapers, each with its title.
    public var choices: [MonitorChoiceItem] = []

    public init() {}
}

/// One entry of the pop-up of «Мониторы».
public struct MonitorChoiceItem: Equatable, Sendable {
    public var choice: MonitorChoice
    public var title: String

    public init(choice: MonitorChoice, title: String) {
        self.choice = choice
        self.title = title
    }
}

/// The sheet «Заставка».
public struct ScreensaverView: Equatable, Sendable {
    /// The agent answers and lists `screensaver`: the controls are shown.
    public var available = false
    /// Why they are absent.
    public var reason: String?
    public var enabled = false
    public var minutes = ScreensaverStatus.defaultMinutes
    public var respectMedia = true
    /// nil: «Текущие обои»; else the library key of the wallpaper it shows.
    public var sourceItemID: String?
    /// A wallpaper the agent names that the library does not hold (its folder name).
    public var sourceElsewhere: String?
    /// What can be chosen: wallpapers of the library that are here and can play (never a
    /// program for Windows), by title.
    public var choices: [LibraryEntry] = []
    /// The state in words: «Заставка включится через 7 мин 30 с.», «Не включится: идёт видео.», …
    public var state = ""
    /// How long the Mac has had no input, as the agent reads it.
    public var detail: String?
    public var active = false
    /// «Показать сейчас» and, when it cannot be pressed, why.
    public var canShowNow = false
    public var showNowReason: String?

    public init() {}

    /// What «Через» sends when its editing ends: nil when the text is what the agent already has
    /// or what was sent from this text before (ending the editing twice sends once); otherwise
    /// the number, or 0 for a text that is not a whole number, which `setScreensaver` refuses
    /// with words.
    public static func minutesToSend(typed: String, shown: Int, alreadySent: String?) -> Int? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != "\(shown)", text != alreadySent else { return nil }
        return Int(text) ?? 0
    }
}

extension AppModel {
    // MARK: - «Мониторы»

    public var monitorsView: MonitorsView {
        var view = MonitorsView()
        guard let snapshot else {
            view.reason = Text.monitorsNeedAgent
            return view
        }
        view.displays = snapshot.displays
        view.positionsKnown = !snapshot.displays.isEmpty && snapshot.displays.allSatisfy { $0.frame != nil }
        if snapshot.displays.isEmpty {
            view.arrangementNote = Text.displaysNone
        } else if !view.positionsKnown {
            view.arrangementNote = Text.monitorsPositionsUnknown
        }
        // The numbers of the drawing with their names: a small rectangle shows only its number.
        if snapshot.displays.count > 1 { view.legend = Text.monitorsLegend(snapshot.displays.map(Text.monitorShortName)) }
        if snapshot.can("layout") {
            view.layoutOffered = true
            view.layout = snapshot.layout.flatMap(DisplayLayout.init(rawValue:))
            if snapshot.displays.count == 1 { view.singleDisplayNote = Text.monitorsSingleDisplay }
        } else {
            view.layoutReason = Text.layoutNotInAgent
        }
        view.choices = monitorChoices()
        return view
    }

    /// The playlists of the library (for an agent that plays playlists), then its wallpapers.
    private func monitorChoices() -> [MonitorChoiceItem] {
        var choices: [MonitorChoiceItem] = []
        if snapshot?.can("playlist") == true {
            for playlist in playlists {
                choices.append(MonitorChoiceItem(choice: .playlist(name: playlist.name), title: Text.monitorChoicePlaylist(playlist.name, count: playlist.presentCount)))
            }
        }
        // 1.1.1 touch-up (review fix): no phone wallpaper is offered, unless a display shows one now.
        let inUse = Set(displays.compactMap { currentChoice(display: $0.id) })
        for entry in wallpaperChoices where !entry.isPortrait || inUse.contains(.wallpaper(id: entry.id)) {
            choices.append(MonitorChoiceItem(choice: .wallpaper(id: entry.id), title: Text.monitorChoiceWallpaper(entry.title, kind: entry.kind)))
        }
        return choices
    }

    /// What a display shows now, as a choice of the pop-up: the library playlist it plays, else
    /// the library wallpaper it shows; nil for anything the library does not hold.
    public func currentChoice(display id: UInt32) -> MonitorChoice? {
        guard let display = displays.first(where: { $0.id == id }) else { return nil }
        if display.playlist != nil, let playlist = libraryPlaylist(of: display) { return .playlist(name: playlist.name) }
        guard let source = display.wallpaper?.source else { return nil }
        let wanted = AppModel.samePlace(source)
        return (wallpaperChoices + items).first { $0.folderPath.map(AppModel.samePlace) == wanted }.map { .wallpaper(id: $0.id) }
    }

    /// A path as two paths to the same folder compare: standardized, symbolic links resolved.
    static func samePlace(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// «Применить» of «Мониторы»: the wallpaper or the playlist for one display (in `clone`
    /// and `span` the agent gives it to every display).
    public static func applyAction(_ choice: MonitorChoice, display: UInt32) -> Action {
        switch choice {
        case .wallpaper(let id): return .apply(itemID: id, display: display)
        case .playlist(let name): return .assignPlaylist(name, display: display)
        }
    }

    /// Changes the layout (capability `layout`).
    func setLayout(_ layout: DisplayLayout) async {
        await refreshAgentState()
        guard let snapshot else {
            fail(Text.monitorsNeedAgent)
            return
        }
        guard snapshot.can("layout") else {
            fail(Text.layoutNotInAgent)
            return
        }
        guard let change = try? AgentRequest.setLayout(layout) else {
            fail(Text.requestNotEncodable("set-layout"))
            return
        }
        _ = conclude(await request(change), success: Text.layoutChanged(layout))
    }

    // MARK: - «Заставка»

    public var screensaverView: ScreensaverView {
        var view = ScreensaverView()
        view.choices = wallpaperChoices
        guard let snapshot else {
            view.reason = Text.screensaverNeedsAgent
            return view
        }
        guard snapshot.can("screensaver") else {
            view.reason = Text.screensaverNotInAgent
            return view
        }
        view.available = true
        let status = snapshot.screensaver ?? ScreensaverStatus()
        view.enabled = status.enabled ?? false
        view.minutes = status.idleMinutes ?? ScreensaverStatus.defaultMinutes
        view.respectMedia = status.respectMedia ?? true
        if case .item(let path) = status.source {
            let wanted = AppModel.samePlace(path)
            if let entry = (wallpaperChoices + items).first(where: { $0.folderPath.map(AppModel.samePlace) == wanted }) {
                view.sourceItemID = entry.id
            } else {
                view.sourceElsewhere = URL(fileURLWithPath: path).lastPathComponent
            }
        }
        // 1.1.1 touch-up (review fix): no phone wallpaper is offered, unless it is the one chosen.
        view.choices = wallpaperChoices.filter { !$0.isPortrait || $0.id == view.sourceItemID }
        view.active = status.active
        let context = ScreensaverContext(pauseReasons: Set(snapshot.displays.flatMap(\.pauseReasons)))
        view.state = Text.screensaverState(status, context: context)
        view.detail = status.idleSeconds.map(Text.screensaverIdle)
        if status.active {
            view.showNowReason = Text.screensaverAlreadyShown
        } else if let block = status.blockedBy, ScreensaverStatus.blocksRequest.contains(block) {
            // The agent refuses a start for these: the button would only end in an error.
            view.showNowReason = Text.screensaverCannotShow(Text.screensaverBlock(block, status: status, context: context))
        } else {
            view.canShowNow = true
        }
        return view
    }


    /// Changes one setting of the screensaver (capability `screensaver`). A wallpaper to show
    /// travels as `set` would carry it: its folder, its sound, its property values, the network
    /// permission of a page, its options and its engine, as far as this agent takes them.
    func setScreensaver(_ change: ScreensaverChange) async {
        await refreshAgentState()
        guard let snapshot else {
            fail(Text.screensaverNeedsAgent)
            return
        }
        guard snapshot.can("screensaver") else {
            fail(Text.screensaverNotInAgent)
            return
        }
        var fields: [String: Any] = [:]
        let success: String
        switch change {
        case .enabled(let on):
            fields["enabled"] = on
            success = on ? Text.screensaverTurnedOn(minutes: snapshot.screensaver?.idleMinutes ?? ScreensaverStatus.defaultMinutes) : Text.screensaverTurnedOff
        case .idleMinutes(let minutes):
            guard ScreensaverStatus.minutesRange.contains(minutes) else {
                fail(Text.screensaverMinutesRefused)
                return
            }
            fields["idleMinutes"] = minutes
            success = Text.screensaverMinutesChanged(minutes)
        case .respectMedia(let on):
            fields["respectMedia"] = on
            success = on ? Text.screensaverRespectsMedia : Text.screensaverIgnoresMedia
        case .source(nil):
            fields["source"] = "current"
            success = Text.screensaverShowsCurrent
        case .displaySource(let uuid, let key, let follow):
            // Round 3: «Настраивается отдельно», one display's own source.
            guard snapshot.can(RoundThreeCapability.screensaverDisplays) else {
                fail(Text.screensaverDisplaysNotInAgent)
                return
            }
            let name = snapshot.displays.first { $0.uuid == uuid }.map(DisplayPresentation.name) ?? uuid
            if follow {
                fields["displays"] = [uuid: NSNull()]
                success = Text.screensaverDisplayFollows(name)
            } else if let key {
                guard let made = await screensaverItem(key: key, snapshot: snapshot) else { return }
                fields["displays"] = [uuid: made.item]
                success = Text.screensaverDisplayShows(name, title: made.title)
            } else {
                fields["displays"] = [uuid: "current"]
                success = Text.screensaverDisplayShowsOwn(name)
            }
        case .source(let key?):
            var subject: SettingsSubject?
            if case .success(let found) = await library.run({ try $0.settingsSubject(key: key) }) { subject = found }
            guard let subject else {
                fail(Text.itemGone)
                return
            }
            if let refusal = Text.kindNotPlayable(subject.shownKind == .unknown ? subject.kind : subject.shownKind, title: subject.title) {
                fail(refusal)
                return
            }
            guard let folder = subject.folderPath else {
                fail(Text.screensaverItemNotHere(subject.title))
                return
            }
            let plan = ApplyPlan(subject: subject, kind: subject.kind, sound: soundDefault)
            var item: [String: Any] = ["path": folder, "muted": plan.muted]
            if !plan.properties.isEmpty { item["properties"] = plan.properties.mapValues(\.jsonObject) }
            if plan.allowNetwork { item["allowNetwork"] = true }
            let options = plan.optionValues(for: snapshot)
            if !options.isEmpty { item["options"] = options.mapValues(\.jsonObject) }
            if let engine = plan.engineName(for: snapshot), !engine.isEmpty { item["engine"] = engine }
            fields["source"] = item
            success = Text.screensaverShowsItem(subject.title)
        }
        guard let change = try? AgentRequest.setScreensaver(fields) else {
            fail(Text.requestNotEncodable("set-screensaver"))
            return
        }
        _ = conclude(await request(change), success: success)
    }

    /// A wallpaper of the library as the screensaver's source carries it (what `set` takes), or
    /// nil after saying why it cannot be one.
    func screensaverItem(key: String, snapshot: AgentSnapshot) async -> (item: [String: Any], title: String)? {
        var subject: SettingsSubject?
        if case .success(let found) = await library.run({ try $0.settingsSubject(key: key) }) { subject = found }
        guard let subject else {
            fail(Text.itemGone)
            return nil
        }
        if let refusal = Text.kindNotPlayable(subject.shownKind == .unknown ? subject.kind : subject.shownKind, title: subject.title) {
            fail(refusal)
            return nil
        }
        guard let folder = subject.folderPath else {
            fail(Text.screensaverItemNotHere(subject.title))
            return nil
        }
        let plan = ApplyPlan(subject: subject, kind: subject.kind, sound: soundDefault)
        var item: [String: Any] = ["path": folder, "muted": plan.muted]
        if !plan.properties.isEmpty { item["properties"] = plan.properties.mapValues(\.jsonObject) }
        if plan.allowNetwork { item["allowNetwork"] = true }
        let options = plan.optionValues(for: snapshot)
        if !options.isEmpty { item["options"] = options.mapValues(\.jsonObject) }
        if let engine = plan.engineName(for: snapshot), !engine.isEmpty { item["engine"] = engine }
        return (item, subject.title)
    }

    /// «Показать сейчас»: the screensaver at once; it ends at the next input.
    func showScreensaver() async {
        await refreshAgentState()
        guard let snapshot else {
            fail(Text.screensaverNeedsAgent)
            return
        }
        guard snapshot.can("screensaver") else {
            fail(Text.screensaverNotInAgent)
            return
        }
        guard let start = try? AgentRequest.screensaver(start: true) else {
            fail(Text.requestNotEncodable("screensaver"))
            return
        }
        _ = conclude(await request(start), success: Text.screensaverStarted)
    }

    // MARK: - What the pop-ups of both sheets offer

    /// Reads every wallpaper of the library that is here and can play, by title, for the two
    /// sheets (the grid's list follows its filter; these do not).
    func loadWallpaperChoices() async {
        var filter = LibraryFilter()
        // Every wallpaper, in a playlist or not (1.1.1 touch-up: playlists are places).
        filter.place = .all
        filter.presence = .present
        filter.sort = .title
        let wanted = filter
        guard case .success(let snapshot) = await library.run({ try $0.snapshot(filter: wanted) }) else { return }
        let choices = snapshot.entries.filter { $0.isPresent && $0.folderPath != nil && Text.kindNotPlayable($0.kind, title: $0.title) == nil }
        if choices != wallpaperChoices {
            wallpaperChoices = choices
            changed()
        }
    }
}
