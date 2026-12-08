import Foundation

// Playlists (docs/02-architecture.md, "Increment 4 contract", section "Playlists"): what a
// `set-playlist` request carries, and the pure state of a playlist that plays on one display
// (`PlaylistRunner`): the order, the position, the failures of the last round and the time
// until the next change. Everything here is free of AppKit and of the real clock, so the tests
// drive it with readings of their own.

/// One wallpaper of a playlist: what `set` takes, plus the client's `key`.
public struct PlaylistItem: Codable, Equatable, Sendable {
    /// Opaque text of the client, returned unchanged in the status.
    public var key: String
    public var path: String
    public var muted: Bool
    public var properties: [String: ControlValue]
    public var allowNetwork: Bool
    /// The playback options the client set for this wallpaper; what is absent has its default.
    public var options: OptionChanges
    /// A scene engine name, or `auto`.
    public var engine: String
    /// Increment 11 (capability `preset-files`): the preset folder whose `files/` are served to
    /// a web wallpaper as a second root. Absent in files written before it existed.
    public var presetRoot: String?
    /// Round 2 of 1.0.0 (capability `playlist-modes`), mode `daytime`: where this item's part
    /// of the day ends, as a share of the day (0.5 is 12:00), Wallpaper Engine's `daytimeend`.
    /// Absent: the item shares the time up to the next marker (or midnight) equally with its
    /// unmarked neighbours.
    public var dayEnd: Double?

    public init(key: String, path: String, muted: Bool = true, properties: [String: ControlValue] = [:],
                allowNetwork: Bool = false, options: OptionChanges = OptionChanges(), engine: String = SceneEngines.automatic,
                presetRoot: String? = nil, dayEnd: Double? = nil) {
        self.dayEnd = dayEnd
        self.presetRoot = presetRoot
        self.key = key
        self.path = path
        self.muted = muted
        self.properties = properties
        self.allowNetwork = allowNetwork
        self.options = options
        self.engine = engine
    }
}

public enum PlaylistOrder: String, Codable, CaseIterable, Sendable {
    /// The items one after another, from the first again after the last.
    case sequence
    /// Every item once in a random order before any repeats; never one item twice in a row.
    case shuffle
}

public enum PlaylistMode: String, Codable, CaseIterable, Sendable {
    /// A change every `interval` seconds of being seen.
    case timer
    /// A change at the local times in `times`.
    case daily
    /// Only `next` and `previous` change the wallpaper.
    case manual
    /// Round 2 of 1.0.0 (capability `playlist-modes`): one step at the agent's first start after
    /// each login («При входе в систему»).
    case logon
    /// The item whose part of the day holds the clock shows («Время суток»); `next` and
    /// `previous` are refused with `no-playlist-step`.
    case daytime
    /// One item per day of the week, at most 7 («День недели»).
    case weekday

    /// True for the modes in which the clock names the item that shows.
    public var followsClock: Bool { self == .daytime || self == .weekday }
}

public enum PlaylistTransition: String, Codable, CaseIterable, Sendable {
    case none
    /// The new wallpaper is prepared behind the old one and faded in when it is ready.
    case fade
}

/// The `playlist` object of a `set-playlist` request, checked.
public struct PlaylistSpec: Codable, Equatable, Sendable {
    public var name: String
    public var items: [PlaylistItem]
    public var order: PlaylistOrder
    public var mode: PlaylistMode
    /// Seconds between changes (mode `timer`), 10 to 86400.
    public var interval: Int?
    /// Local times "HH:MM" (mode `daily`), sorted, without repeats.
    public var times: [String]
    public var transition: PlaylistTransition
    /// Length of a fade, 0.2 to 5 seconds.
    public var transitionSeconds: Double
    /// The index to begin with, when the request named one.
    public var start: Int?

    // Round 2 of 1.0.0, capability `playlist-modes`.

    /// «Сменять обои по окончании видео» (mode `timer`): a video item is left when it has played
    /// to its end once, whatever the timer says.
    public var changeOnVideoEnd: Bool
    /// «Разрешить смену обоев на паузе» (mode `timer`): the timer counts and the change is made
    /// also while the wallpaper is held or cannot be seen.
    public var changeWhilePaused: Bool
    /// «Всегда начинать с первых обоев»: at a start of the agent the playlist begins with its
    /// first item instead of the saved position.
    public var beginFirst: Bool
    /// «Первые обои только при запуске» (with `beginFirst`): the first item shows only at a
    /// start; the changes afterwards go through the other items.
    public var intro: Bool
    /// Mode `weekday`: the day the first item belongs to, 0 Monday to 6 Sunday.
    public var weekStart: Int

    public init(name: String, items: [PlaylistItem], order: PlaylistOrder = .sequence, mode: PlaylistMode = .manual,
                interval: Int? = nil, times: [String] = [], transition: PlaylistTransition = .none,
                transitionSeconds: Double = PlaylistSpec.defaultTransitionSeconds, start: Int? = nil,
                changeOnVideoEnd: Bool = false, changeWhilePaused: Bool = false, beginFirst: Bool = false, intro: Bool = false,
                weekStart: Int = 0) {
        self.changeOnVideoEnd = changeOnVideoEnd
        self.changeWhilePaused = changeWhilePaused
        self.beginFirst = beginFirst
        self.intro = intro
        self.weekStart = weekStart
        self.name = name
        self.items = items
        self.order = order
        self.mode = mode
        self.interval = interval
        self.times = times
        self.transition = transition
        self.transitionSeconds = transitionSeconds
        self.start = start
    }

    enum CodingKeys: String, CodingKey {
        case name, items, order, mode, interval, times, transition, transitionSeconds, start
        case changeOnVideoEnd, changeWhilePaused, beginFirst, intro, weekStart
    }

    /// What an agent before round 2 saved has none of the new names: their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        items = try container.decode([PlaylistItem].self, forKey: .items)
        order = try container.decode(PlaylistOrder.self, forKey: .order)
        mode = try container.decode(PlaylistMode.self, forKey: .mode)
        interval = try container.decodeIfPresent(Int.self, forKey: .interval)
        times = try container.decodeIfPresent([String].self, forKey: .times) ?? []
        transition = try container.decode(PlaylistTransition.self, forKey: .transition)
        transitionSeconds = try container.decodeIfPresent(Double.self, forKey: .transitionSeconds) ?? Self.defaultTransitionSeconds
        start = try container.decodeIfPresent(Int.self, forKey: .start)
        changeOnVideoEnd = try container.decodeIfPresent(Bool.self, forKey: .changeOnVideoEnd) ?? false
        changeWhilePaused = try container.decodeIfPresent(Bool.self, forKey: .changeWhilePaused) ?? false
        beginFirst = try container.decodeIfPresent(Bool.self, forKey: .beginFirst) ?? false
        intro = try container.decodeIfPresent(Bool.self, forKey: .intro) ?? false
        let day = try container.decodeIfPresent(Int.self, forKey: .weekStart) ?? 0
        weekStart = (0...6).contains(day) ? day : 0
    }

    /// 1 to 1000 items since round 2 of 1.0.0 (500 before). The same wallpaper may be in the
    /// list several times; each of its places has a key of its own.
    public static let maximumItems = 1000
    /// Mode `weekday`.
    public static let maximumWeekdayItems = 7
    public static let intervalRange = 10...86_400
    public static let transitionRange = 0.2...5.0
    public static let defaultTransitionSeconds = 1.0
    public static let maximumTimes = 100
    public static let maximumNameLength = 200

    /// Whether two playlists change at the same moments: the same mode, interval and times. The
    /// time left until the next change is kept over a `set-playlist` only then.
    public func hasSameSchedule(as other: PlaylistSpec) -> Bool {
        mode == other.mode && interval == other.interval && times == other.times
    }

    /// True when the first item is an intro: it shows at a start only and the changes go
    /// through the others (`intro` needs `beginFirst` and a second item).
    public var hasIntro: Bool { intro && beginFirst && items.count > 1 }

    /// The items the changes go through, as indices: all of them, or all but the intro.
    public var rotation: [Int] { hasIntro ? Array(1..<items.count) : Array(items.indices) }

    /// Mode `daytime`: for each item the share of the day at which its part ends, the last one
    /// 1 (midnight). A marker (`dayEnd`) counts when it lies after the marker before it and
    /// before midnight; the items without one share the time up to the next marker equally,
    /// as Wallpaper Engine lays them out.
    public static func dayEnds(of items: [PlaylistItem]) -> [Double] {
        guard !items.isEmpty else { return [] }
        var markers: [Double?] = []
        var last = 0.0
        for (index, item) in items.enumerated() {
            if index == items.count - 1 {
                markers.append(1)
            } else if let end = item.dayEnd, end.isFinite, end > last, end < 1 {
                markers.append(end)
                last = end
            } else {
                markers.append(nil)
            }
        }
        var ends: [Double] = []
        var from = 0.0
        var index = 0
        while index < markers.count {
            var next = index
            while markers[next] == nil { next += 1 }
            let to = markers[next] ?? 1
            let parts = Double(next - index + 1)
            for step in 0...(next - index) { ends.append(from + (to - from) * Double(step + 1) / parts) }
            from = to
            index = next + 1
        }
        return ends
    }

    /// The share of the day the clock on the wall shows at `wall`, 0 up to (not including) 1:
    /// its hour, minute and second over 24 hours. Not the time since midnight: on a day when
    /// the clock is set forward or back that differs by an hour, and a marker written "12:00"
    /// means noon on the wall on every day (review of round 2).
    public static func dayFraction(wall: Double, in zone: TimeZone) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: Date(timeIntervalSince1970: wall))
        let hour: Int = parts.hour ?? 0, minute: Int = parts.minute ?? 0, second: Int = parts.second ?? 0
        let whole: Int = hour * 3600 + minute * 60 + second
        let seconds: Double = Double(whole) + Double(parts.nanosecond ?? 0) / 1_000_000_000
        return min(max(seconds / 86_400, 0), 0.999_999)
    }

    /// The day of the week at `wall`, 0 Monday to 6 Sunday.
    public static func weekday(wall: Double, in zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // The calendar counts 1 Sunday to 7 Saturday.
        return (calendar.component(.weekday, from: Date(timeIntervalSince1970: wall)) + 5) % 7
    }

    /// The item the clock names, in the modes that follow it; nil in the others.
    public func scheduledIndex(wall: Double, in zone: TimeZone) -> Int? {
        switch mode {
        case .daytime:
            let now = Self.dayFraction(wall: wall, in: zone)
            let ends = Self.dayEnds(of: items)
            return ends.firstIndex { now < $0 } ?? max(0, items.count - 1)
        case .weekday:
            guard !items.isEmpty else { return nil }
            return ((Self.weekday(wall: wall, in: zone) - weekStart + 7) % 7) % items.count
        default:
            return nil
        }
    }

    /// Seconds from `wall` to the moment the clock names another item (the end of the item's
    /// part of the day, or midnight); nil in the modes that do not follow the clock.
    public func secondsUntilScheduledChange(wall: Double, in zone: TimeZone) -> Double? {
        guard mode.followsClock else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = Date(timeIntervalSince1970: wall)
        let start = calendar.startOfDay(for: now)
        let midnight = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let untilMidnight = max(0, midnight.timeIntervalSince(now))
        if mode == .daytime {
            // A marker is a time on the wall clock. Where the clock is set forward or back on
            // the way, the way is an hour shorter or longer, and the item the clock names can
            // change at that very moment (the clock jumps over a marker, or back behind one).
            let ends = Self.dayEnds(of: items)
            let showing = scheduledIndex(wall: wall, in: zone)
            var at = now
            var total = 0.0
            for _ in 0..<4 {
                let fraction = Self.dayFraction(wall: at.timeIntervalSince1970, in: zone)
                // The end of the part of the day the clock is in; the last part ends at midnight.
                let end = ends.first(where: { fraction < $0 }) ?? 1
                let wait: Double = end < 1 ? (end - fraction) * 86_400 : midnight.timeIntervalSince(at)
                guard wait > 0 else { break }
                if let change = zone.nextDaylightSavingTimeTransition(after: at), change.timeIntervalSince(at) < wait {
                    total += change.timeIntervalSince(at)
                    at = change
                    if scheduledIndex(wall: change.timeIntervalSince1970, in: zone) != showing { break }
                    continue
                }
                total += wait
                break
            }
            return min(max(0, total), untilMidnight)
        }
        return untilMidnight
    }

    /// The fade length, or nil for no fade.
    public var fadeSeconds: Double? { transition == .fade ? transitionSeconds : nil }

    /// "HH:MM" to minutes after midnight, or nil.
    public static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let hours = Int(parts[0]), let minutes = Int(parts[1]), (0...23).contains(hours), (0...59).contains(minutes) else { return nil }
        return hours * 60 + minutes
    }

    /// Reads the `playlist` object of a request (a value produced by `JSONSerialization`). A
    /// missing or mistyped field is `bad-request`; a value out of its range is `invalid-property`,
    /// as for the options.
    public static func parse(_ raw: Any) -> Result<PlaylistSpec, Failure> {
        func bad(_ text: String) -> Result<PlaylistSpec, Failure> { .failure(Failure(.badRequest, text)) }
        func invalid(_ text: String) -> Result<PlaylistSpec, Failure> { .failure(Failure(.invalidProperty, text)) }
        guard let object = raw as? [String: Any] else { return bad("field \"playlist\" must be an object") }
        guard let name = object["name"] as? String else { return bad("the playlist needs a \"name\" (a string)") }
        guard name.count <= maximumNameLength else { return invalid("the name of a playlist has at most \(maximumNameLength) characters") }
        guard let rawItems = object["items"] as? [Any] else { return bad("the playlist needs \"items\" (an array of objects)") }
        guard !rawItems.isEmpty, rawItems.count <= maximumItems else {
            return invalid("a playlist has 1 to \(maximumItems) items, not \(rawItems.count)")
        }
        var items: [PlaylistItem] = []
        for (index, rawItem) in rawItems.enumerated() {
            switch PlaylistItem.parse(rawItem) {
            case .success(let item): items.append(item)
            case .failure(let failure): return .failure(Failure(failure.code, "item \(index): \(failure.message)"))
            }
        }
        func choice<T: RawRepresentable & CaseIterable>(_ field: String, _ type: T.Type, default value: T) -> Result<T, Failure> where T.RawValue == String {
            guard let rawValue = object[field], !(rawValue is NSNull) else { return .success(value) }
            let known = T.allCases.map(\.rawValue).joined(separator: ", ")
            guard let text = rawValue as? String, let parsed = T(rawValue: text) else {
                return .failure(Failure(.badRequest, "field \"\(field)\" takes \(known)"))
            }
            return .success(parsed)
        }
        let order: PlaylistOrder, mode: PlaylistMode, transition: PlaylistTransition
        switch choice("order", PlaylistOrder.self, default: .sequence) {
        case .success(let value): order = value
        case .failure(let failure): return .failure(failure)
        }
        switch choice("mode", PlaylistMode.self, default: .manual) {
        case .success(let value): mode = value
        case .failure(let failure): return .failure(failure)
        }
        switch choice("transition", PlaylistTransition.self, default: .none) {
        case .success(let value): transition = value
        case .failure(let failure): return .failure(failure)
        }
        func number(_ field: String) -> Double? {
            guard let value = object[field] as? NSNumber, !ControlRequest.isBoolean(value), value.doubleValue.isFinite else { return nil }
            return value.doubleValue
        }
        func given(_ field: String) -> Bool { object[field] != nil && !(object[field] is NSNull) }
        var interval: Int?
        if mode == .timer {
            guard given("interval") else { return bad("mode \"timer\" needs \"interval\" (seconds, \(intervalRange.lowerBound) to \(intervalRange.upperBound))") }
            guard let value = number("interval"), value == value.rounded(), value >= Double(intervalRange.lowerBound),
                  value <= Double(intervalRange.upperBound) else {
                return invalid("\"interval\" takes a whole number of seconds from \(intervalRange.lowerBound) to \(intervalRange.upperBound)")
            }
            interval = Int(value)
        }
        var times: [String] = []
        if mode == .daily {
            guard given("times") else { return bad("mode \"daily\" needs \"times\" (an array of \"HH:MM\")") }
            guard let rawTimes = object["times"] as? [Any] else { return bad("field \"times\" must be an array of \"HH:MM\"") }
            guard !rawTimes.isEmpty, rawTimes.count <= maximumTimes else {
                return invalid("\"times\" holds 1 to \(maximumTimes) times, not \(rawTimes.count)")
            }
            var seen: Set<Int> = []
            for rawTime in rawTimes {
                guard let text = rawTime as? String, let minutes = minutes(text) else {
                    return invalid("a time of \"times\" is written \"HH:MM\" from 00:00 to 23:59, not \(Self.shown(rawTime))")
                }
                seen.insert(minutes)
            }
            times = seen.sorted().map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
        }
        var transitionSeconds = defaultTransitionSeconds
        if given("transitionSeconds") {
            guard let value = number("transitionSeconds"), transitionRange.contains(value) else {
                return invalid("\"transitionSeconds\" takes a number from \(transitionRange.lowerBound) to \(Int(transitionRange.upperBound)), not \(Self.shown(object["transitionSeconds"] as Any))")
            }
            transitionSeconds = value
        }
        var start: Int?
        if given("start") {
            guard let value = number("start"), value == value.rounded(), value >= 0, value < Double(items.count) else {
                return invalid("\"start\" takes an index from 0 to \(items.count - 1), not \(Self.shown(object["start"] as Any))")
            }
            start = Int(value)
        }
        var flags: [String: Bool] = [:]
        for field in ["changeOnVideoEnd", "changeWhilePaused", "beginFirst", "intro"] where given(field) {
            guard let value = object[field] as? NSNumber, ControlRequest.isBoolean(value) else {
                return bad("field \"\(field)\" must be true or false")
            }
            flags[field] = value.boolValue
        }
        var weekStart = 0
        if given("weekStart") {
            // (`Int(exactly:)`: a number far out of range must be refused, not converted.)
            guard let value = number("weekStart"), let day = Int(exactly: value), (0...6).contains(day) else {
                return invalid("\"weekStart\" takes a day from 0 (Monday) to 6 (Sunday), not \(Self.shown(object["weekStart"] as Any))")
            }
            weekStart = day
        }
        if mode == .weekday, items.count > maximumWeekdayItems {
            return invalid("a playlist of the mode \"weekday\" has at most \(maximumWeekdayItems) items, not \(items.count)")
        }
        if mode == .daytime {
            // The markers rise; the last item always ends at midnight, whatever it says.
            var last = 0.0
            for (index, item) in items.dropLast().enumerated() {
                guard let end = item.dayEnd else { continue }
                guard end > last else {
                    return invalid("item \(index): \"dayEnd\" must lie after the one before it (the parts of the day follow the list)")
                }
                last = end
            }
        }
        return .success(PlaylistSpec(name: name, items: items, order: order, mode: mode, interval: interval, times: times,
                                     transition: transition, transitionSeconds: transitionSeconds, start: start,
                                     changeOnVideoEnd: flags["changeOnVideoEnd"] ?? false,
                                     changeWhilePaused: flags["changeWhilePaused"] ?? false,
                                     beginFirst: flags["beginFirst"] ?? false, intro: flags["intro"] ?? false, weekStart: weekStart))
    }

    static func shown(_ value: Any) -> String {
        if let text = value as? String { return "\"\(text)\"" }
        if let number = value as? NSNumber {
            return ControlRequest.isBoolean(number) ? (number.boolValue ? "true" : "false") : "\(number)"
        }
        return value is NSNull ? "null" : "that value"
    }

    /// For `JSONSerialization` (the client sends it this way).
    public var jsonObject: [String: Any] {
        var object: [String: Any] = ["name": name, "items": items.map(\.jsonObject), "order": order.rawValue,
                                     "mode": mode.rawValue, "transition": transition.rawValue]
        if let interval { object["interval"] = interval }
        if mode == .daily { object["times"] = times }
        if transition == .fade { object["transitionSeconds"] = transitionSeconds }
        if let start { object["start"] = start }
        if changeOnVideoEnd { object["changeOnVideoEnd"] = true }
        if changeWhilePaused { object["changeWhilePaused"] = true }
        if beginFirst { object["beginFirst"] = true }
        if intro { object["intro"] = true }
        if weekStart != 0 { object["weekStart"] = weekStart }
        return object
    }
}

extension PlaylistItem {
    /// One object of `items`: what `set` takes (`path`, `muted`, `properties`, `allowNetwork`,
    /// `options`, `engine`) plus `key`.
    public static func parse(_ raw: Any) -> Result<PlaylistItem, Failure> {
        func bad(_ text: String) -> Result<PlaylistItem, Failure> { .failure(Failure(.badRequest, text)) }
        guard let object = raw as? [String: Any] else { return bad("an item must be an object") }
        guard let key = object["key"] as? String else { return bad("an item needs a \"key\" (a string)") }
        guard let path = object["path"] as? String, !path.isEmpty else { return bad("an item needs a \"path\" (a non-empty string)") }
        guard path.hasPrefix("/") else { return bad("field \"path\" must be an absolute path") }
        var item = PlaylistItem(key: key, path: path)
        if let rawMuted = object["muted"], !(rawMuted is NSNull) {
            guard let number = rawMuted as? NSNumber, ControlRequest.isBoolean(number) else { return bad("field \"muted\" must be true or false") }
            item.muted = number.boolValue
        }
        if let rawAllow = object["allowNetwork"], !(rawAllow is NSNull) {
            guard let number = rawAllow as? NSNumber, ControlRequest.isBoolean(number) else { return bad("field \"allowNetwork\" must be true or false") }
            item.allowNetwork = number.boolValue
        }
        if let rawProperties = object["properties"], !(rawProperties is NSNull) {
            switch ControlRequest.propertyValues(from: rawProperties) {
            case .success(let values): item.properties = values
            case .failure(let error): return .failure(Failure(error.code, error.message))
            }
        }
        if let rawEngine = object["engine"], !(rawEngine is NSNull) {
            guard let name = rawEngine as? String, !name.isEmpty else {
                return bad("field \"engine\" must be the name of a scene engine or \"\(SceneEngines.automatic)\"")
            }
            item.engine = name.lowercased()
        }
        if let rawOptions = object["options"], !(rawOptions is NSNull) {
            switch OptionChanges.parse(rawOptions) {
            // A null in an item means the default, which is what an absent name means too.
            case .success(let changes): item.options = changes.withoutResets
            case .failure(let failure): return .failure(failure)
            }
        }
        if let rawRoot = object["presetRoot"], !(rawRoot is NSNull) {
            switch ControlRequest.presetRoot(from: rawRoot) {
            case .success(let root): item.presetRoot = root
            case .failure(let error): return .failure(Failure(error.code, error.message))
            }
        }
        if let rawEnd = object["dayEnd"], !(rawEnd is NSNull) {
            // A share of the day above 0 and below 1 (Wallpaper Engine's `daytimeend`), or "HH:MM".
            if let number = rawEnd as? NSNumber, !ControlRequest.isBoolean(number), number.doubleValue > 0, number.doubleValue < 1 {
                item.dayEnd = number.doubleValue
            } else if let text = rawEnd as? String, let minutes = PlaylistSpec.minutes(text), minutes > 0 {
                item.dayEnd = Double(minutes) / 1440
            } else {
                return .failure(Failure(.invalidProperty, "field \"dayEnd\" takes a share of the day above 0 and below 1, or a time "
                    + "\"HH:MM\" from 00:01 to 23:59, not \(PlaylistSpec.shown(rawEnd))"))
            }
        }
        return .success(item)
    }

    public var jsonObject: [String: Any] {
        var object: [String: Any] = ["key": key, "path": path, "muted": muted]
        if !properties.isEmpty { object["properties"] = properties.mapValues(\.jsonObject) }
        if allowNetwork { object["allowNetwork"] = true }
        if !options.isEmpty { object["options"] = options.jsonObject }
        if engine != SceneEngines.automatic { object["engine"] = engine }
        if let presetRoot { object["presetRoot"] = presetRoot }
        if let dayEnd { object["dayEnd"] = dayEnd }
        return object
    }
}

// MARK: - Time

/// One reading of the two clocks a playlist needs: the wall clock (for daily times) and a clock
/// that only ever moves forward and goes on during sleep (for telling a change of the wall clock
/// from time that passed).
public struct PlaylistClockReading: Equatable, Sendable {
    /// Seconds since 1970.
    public var wall: Double
    /// Seconds of a clock that counts during sleep too and is never set (CLOCK_MONOTONIC).
    public var monotonic: Double

    public init(wall: Double, monotonic: Double) {
        self.wall = wall
        self.monotonic = monotonic
    }

    /// The system's clocks now.
    public static func now() -> PlaylistClockReading {
        PlaylistClockReading(wall: Date().timeIntervalSince1970,
                             monotonic: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000)
    }

    public func advanced(by seconds: Double) -> PlaylistClockReading {
        PlaylistClockReading(wall: wall + seconds, monotonic: monotonic + seconds)
    }
}

/// When a playlist changes next, counting only time in which the wallpaper is seen.
///
/// - `timer`: the seconds the wallpaper was seen since the last change are summed (`seenSeconds`);
///   the change falls due at `interval`. Time while it is held (covered, locked, asleep, paused)
///   does not count, so a held display never falls due.
/// - `daily`: the next of the `times` after the last change is a wall-clock moment (`nextDue`).
///   When it has passed, the change is pending; it happens when the wallpaper is seen, once,
///   however many times passed meanwhile (sleep, a covered desktop, the agent not running).
/// - A change of the wall clock (set by hand, a time-zone change) is told from time that passed by
///   comparing the wall clock with the monotonic one: when they disagree by more than
///   `clockJumpTolerance`, or the time zone differs from the one `nextDue` was worked out in, the
///   next daily time is worked out again from the new clock and nothing changes on its account.
/// - `manual`: never due.
public struct PlaylistSchedule: Codable, Equatable, Sendable {
    public var mode: PlaylistMode
    public var interval: Int?
    public var times: [String]
    /// Timer: seconds seen since the last change.
    public private(set) var seenSeconds: Double = 0
    /// Daily: the wall-clock moment of the next change.
    public private(set) var nextDue: Double?
    /// Daily: the time zone `nextDue` was worked out in.
    public private(set) var timeZone: String?
    /// Daily: a time has passed; the change happens when the wallpaper is seen.
    public private(set) var pending = false

    // Not kept between runs: what the last observation saw.
    private var seenSince: Double?
    private var lastReading: PlaylistClockReading?

    /// A difference between the wall clock and the monotonic clock beyond this is a clock change.
    public static let clockJumpTolerance: Double = 90

    enum CodingKeys: String, CodingKey { case mode, interval, times, seenSeconds, nextDue, timeZone, pending }

    /// Equal when what is saved is equal (the readings of a run are not part of it).
    public static func == (lhs: PlaylistSchedule, rhs: PlaylistSchedule) -> Bool {
        lhs.mode == rhs.mode && lhs.interval == rhs.interval && lhs.times == rhs.times && lhs.seenSeconds == rhs.seenSeconds
            && lhs.nextDue == rhs.nextDue && lhs.timeZone == rhs.timeZone && lhs.pending == rhs.pending
    }

    public init(spec: PlaylistSpec, at reading: PlaylistClockReading, timeZone zone: TimeZone = .current) {
        mode = spec.mode
        interval = spec.interval
        times = spec.times
        restart(at: reading, timeZone: zone)
    }

    /// A change has just happened: the count starts again.
    public mutating func restart(at reading: PlaylistClockReading, timeZone zone: TimeZone = .current) {
        seenSeconds = 0
        pending = false
        if seenSince != nil { seenSince = reading.monotonic }
        lastReading = reading
        if mode == .daily {
            nextDue = Self.nextOccurrence(of: times, after: reading.wall, in: zone)
            timeZone = zone.identifier
        } else {
            nextDue = nil
            timeZone = nil
        }
    }

    /// Brings the schedule up to `reading`. `seen` is whether the wallpaper could be seen since the
    /// last observation (the caller observes at every change of it).
    public mutating func observe(at reading: PlaylistClockReading, seen: Bool, timeZone zone: TimeZone = .current) {
        if let since = seenSince {
            seenSeconds += max(0, reading.monotonic - since)
        }
        seenSince = seen ? reading.monotonic : nil
        guard mode == .daily else {
            lastReading = reading
            return
        }
        var clockChanged = false
        if let last = lastReading {
            let expected = last.wall + (reading.monotonic - last.monotonic)
            if abs(reading.wall - expected) > Self.clockJumpTolerance { clockChanged = true }
        }
        if timeZone != zone.identifier { clockChanged = true }
        lastReading = reading
        if clockChanged, !pending {
            nextDue = Self.nextOccurrence(of: times, after: reading.wall, in: zone)
            timeZone = zone.identifier
            return
        }
        if let nextDue, reading.wall >= nextDue { pending = true }
    }

    /// The playlist is put away for a while (into a snapshot, into what the layout `separate`
    /// keeps while another layout is in force) or taken out again: the count of seen time is
    /// closed where the last observation left it, so that the time until the next observation,
    /// in which the playlist did not play, is not counted as time it was seen. It is what a
    /// schedule read back from the saved state has (`seenSince` is not kept between runs).
    /// Review of increment 11: a snapshot restored 700 s after it was taken had counted them
    /// and showed the next item.
    public mutating func rest() {
        seenSince = nil
    }

    /// True while the count of seen time is open (the wallpaper was seen at the last observation).
    public var isCounting: Bool { seenSince != nil }

    /// True when a change is due; the caller makes it only while the wallpaper is seen.
    public var isDue: Bool {
        switch mode {
        // The modes that follow the clock, and `logon`, fall due in the runner (`PlaylistRunner.isDue`).
        case .manual, .logon, .daytime, .weekday: return false
        case .timer: return Double(interval ?? Int.max) <= seenSeconds + 0.000_5
        case .daily: return pending
        }
    }

    /// Seconds until the next change for the status (nil in `manual`). While held, a timer stands
    /// still and a pending daily change shows 0.
    public func secondsUntilChange(at reading: PlaylistClockReading) -> Double? {
        switch mode {
        case .manual, .logon, .daytime, .weekday:
            return nil
        case .timer:
            var seen = seenSeconds
            if let since = seenSince { seen += max(0, reading.monotonic - since) }
            return max(0, Double(interval ?? 0) - seen)
        case .daily:
            if pending { return 0 }
            guard let nextDue else { return nil }
            return max(0, nextDue - reading.wall)
        }
    }

    /// How long the caller may wait before it has to look again while the wallpaper is seen: the
    /// moment the change falls due. Nil when nothing can fall due (`manual`, or not seen).
    public func wakeUp(at reading: PlaylistClockReading) -> Double? {
        guard mode == .timer || mode == .daily, seenSince != nil else { return nil }
        if isDue { return 0 }
        return secondsUntilChange(at: reading)
    }

    /// The first of `times` (local "HH:MM" in `zone`) strictly after `wall`.
    public static func nextOccurrence(of times: [String], after wall: Double, in zone: TimeZone) -> Double? {
        let minutes = times.compactMap(PlaylistSpec.minutes).sorted()
        guard !minutes.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = Date(timeIntervalSince1970: wall)
        let today = calendar.startOfDay(for: now)
        var best: Date?
        for dayOffset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            for minute in minutes {
                // Hours and minutes through the calendar, so a day with a daylight-saving change
                // keeps the local time (a time that does not exist that day moves to the next hour).
                guard let moment = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day),
                      moment > now else { continue }
                if best == nil || moment < best! { best = moment }
            }
            if best != nil { break }
        }
        return best?.timeIntervalSince1970
    }
}

// MARK: - Order

/// A small random number generator whose state can be saved (SplitMix64), so a shuffled order
/// comes back the same after a restart.
public struct PlaylistRandom: Codable, Equatable, Sendable, RandomNumberGenerator {
    public private(set) var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// An item that could not be shown, with its code and text (`playlist.failures`).
public struct PlaylistFailure: Codable, Equatable, Sendable {
    public var key: String
    public var code: String
    public var error: String
    /// Which attempt of the playlist it was, to keep only the last round.
    public var attempt: Int

    public init(key: String, code: String, error: String, attempt: Int) {
        self.key = key
        self.code = code
        self.error = error
        self.attempt = attempt
    }
}

/// The state of a playlist that plays on one display: its items, the order of the current round,
/// what shows, the failures of the last round and the schedule. Saved with the display.
///
/// Order:
/// - `sequence`: the next item is the one after the current, the first after the last.
/// - `shuffle`: a round is a random order of all items, each once; the next round is a new random
///   order whose first item is not the last item of the round before (with two or more items).
///   `previous` goes back through what was shown (up to `historyLimit` items) and `next` then
///   comes forward again before the round goes on, so going back and forth never breaks the rule
///   that every item comes once before any repeats. `position` is the place of the newest item
///   that showed, not of the one `previous` went back to; `previous` with no history left takes
///   an item the round has not had (`itemBeforeHistory`).
/// - A new list with the item that shows in it continues the round (`continuedRound`).
/// - A failed item is skipped in the direction of the change; when every item failed one after
///   another (`count` attempts in a row) the round has failed.
public struct PlaylistRunner: Codable, Equatable, Sendable {
    public private(set) var spec: PlaylistSpec
    /// Shuffle: the current round, as indices into `spec.items`. Sequence: unused.
    public private(set) var round: [Int]
    /// Shuffle: the place in `round` of the newest item the round got to (the current item,
    /// unless `previous` went back from it); `next` goes on from here once `forward` is empty.
    public private(set) var position: Int
    /// The item that is shown, or the one being tried; an index into `spec.items`.
    public private(set) var current: Int
    /// True while `current` really shows (false after a round in which everything failed, and
    /// before the first item showed).
    public private(set) var showing: Bool
    /// What was shown before, the latest last (for `previous`).
    public private(set) var back: [Int]
    /// What `previous` went back over, the nearest last (for `next`).
    public private(set) var forward: [Int]
    public private(set) var random: PlaylistRandom
    public private(set) var failureList: [PlaylistFailure]
    /// Attempts made so far, failed or not.
    public private(set) var attempts: Int
    /// Failed attempts in a row.
    public private(set) var failedInARow: Int
    public var schedule: PlaylistSchedule
    /// Round 2 of 1.0.0, the modes that follow the clock: the item the clock named when the
    /// playlist last acted on it. A change is due when the clock names another one; an item that
    /// could not be shown is not tried again until then.
    public private(set) var scheduledHandled: Int?
    /// Mode `logon`: the login session (`LoginSession`) the playlist last stepped in, or was set in.
    public private(set) var logonSession: String?

    public static let historyLimit = 100

    public enum Direction: String, Sendable { case next, previous }

    /// A new playlist. `seed` makes the shuffled order (the system's randomness when nil).
    public init(spec: PlaylistSpec, at reading: PlaylistClockReading, seed: UInt64? = nil, timeZone: TimeZone = .current) {
        self.spec = spec
        random = PlaylistRandom(seed: seed ?? UInt64.random(in: 0...UInt64.max))
        let first = spec.start ?? 0
        current = first
        showing = false
        back = []
        forward = []
        failureList = []
        attempts = 0
        failedInARow = 0
        round = []
        position = 0
        schedule = PlaylistSchedule(spec: spec, at: reading, timeZone: timeZone)
        if let scheduled = spec.scheduledIndex(wall: reading.wall, in: timeZone) {
            // The clock names the item; a `start` of the request wins until the clock moves on.
            scheduledHandled = scheduled
            if spec.start == nil { current = scheduled }
        }
        if spec.order == .shuffle, !spec.mode.followsClock { startRound(beginningWith: first) }
    }

    public var count: Int { spec.items.count }
    public var currentItem: PlaylistItem { spec.items[current] }
    /// The key of the item that shows, nil when none does.
    public var showingKey: String? { showing ? spec.items[current].key : nil }
    /// The failures of the last round, oldest first.
    public var failures: [PlaylistFailure] { failureList }
    /// True when the last `count` attempts all failed.
    public var roundFailed: Bool { failedInARow >= count }

    // MARK: The clock (round 2 of 1.0.0)

    /// False in the mode `daytime`, where the clock alone names the item: `next` and `previous`
    /// are refused with `no-playlist-step`. Also false for a list of one item.
    public var canStep: Bool { spec.mode != .daytime && count > 1 }

    /// True when a change is due: the timer or a daily time (`PlaylistSchedule.isDue`), or, in
    /// the modes that follow the clock, the clock names another item than the one last acted on.
    public func isDue(at reading: PlaylistClockReading, timeZone: TimeZone = .current) -> Bool {
        if let scheduled = spec.scheduledIndex(wall: reading.wall, in: timeZone) { return scheduled != scheduledHandled }
        return schedule.isDue
    }

    /// Seconds until the next change for the status; nil when nothing is scheduled.
    public func secondsUntilChange(at reading: PlaylistClockReading, timeZone: TimeZone = .current) -> Double? {
        if spec.mode.followsClock {
            if isDue(at: reading, timeZone: timeZone) { return 0 }
            return spec.secondsUntilScheduledChange(wall: reading.wall, in: timeZone)
        }
        return schedule.secondsUntilChange(at: reading)
    }

    /// How long the caller may wait before it looks again. `counting`: the playlist's time
    /// counts now (the wallpaper is seen, or `changeWhilePaused`).
    public func wakeUp(at reading: PlaylistClockReading, counting: Bool, timeZone: TimeZone = .current) -> Double? {
        if spec.mode.followsClock {
            guard counting else { return nil }
            return secondsUntilChange(at: reading, timeZone: timeZone)
        }
        return schedule.wakeUp(at: reading)
    }

    /// The clock's item becomes the current one (not yet shown), in the modes that follow the
    /// clock; the item that is left goes into the history. Returns false when the clock names
    /// nothing (another mode).
    @discardableResult
    public mutating func followClock(at reading: PlaylistClockReading, timeZone: TimeZone = .current) -> Bool {
        guard let scheduled = spec.scheduledIndex(wall: reading.wall, in: timeZone) else { return false }
        scheduledHandled = scheduled
        guard scheduled != current || !showing else { return true }
        if showing, scheduled != current { Self.remember(current, in: &back) }
        forward = []
        if scheduled != current { showing = false }
        current = scheduled
        return true
    }

    /// A start of the agent (`beginFirst`): the playlist begins with its first item, whatever
    /// position was saved. Returns true when it changed anything.
    @discardableResult
    public mutating func beginAtStart() -> Bool {
        guard spec.beginFirst, !spec.mode.followsClock else { return false }
        back = []
        forward = []
        failedInARow = 0
        let changed = current != 0 || !showing
        current = 0
        showing = false
        // The first item begins the round; an intro is no part of the rounds after it.
        if spec.order == .shuffle { startRound(beginningWith: 0) }
        return changed
    }

    /// Mode `logon`: `session` is the login session the agent runs in (`LoginSession`). True
    /// when the playlist has not acted in it yet, so that one step is due; the session is kept
    /// either way. In another mode it is only kept.
    public mutating func noteLogin(_ session: String) -> Bool {
        defer { logonSession = session }
        return spec.mode == .logon && logonSession != nil && logonSession != session
    }

    // MARK: Order

    /// A new shuffled round. `first` (when given) comes first; otherwise the first item is never
    /// the item that showed last.
    private mutating func startRound(beginningWith first: Int?) {
        // The changes go through the rotation: every item, or every item but the intro.
        var order = spec.rotation
        order.shuffle(using: &random)
        if let first, !order.contains(first) {
            // The intro begins the first round and is no part of the ones after it.
            order.insert(first, at: 0)
        } else if let first, let index = order.firstIndex(of: first) {
            order.swapAt(0, index)
        } else if order.count > 1, order[0] == current {
            let other = 1 + Int(random.next() % UInt64(order.count - 1))
            order.swapAt(0, other)
        }
        round = order
        position = 0
    }

    /// The item a change in `direction` goes to, made current (not yet shown). The item that is
    /// left goes into the history.
    @discardableResult
    public mutating func step(_ direction: Direction) -> Int {
        let left = current
        switch direction {
        case .next:
            if let ahead = forward.popLast() {
                current = ahead
            } else {
                switch spec.order {
                case .sequence:
                    current = neighbour(of: current, by: 1)
                case .shuffle:
                    if position + 1 < round.count {
                        position += 1
                    } else {
                        startRound(beginningWith: nil)
                    }
                    current = round[position]
                }
            }
            // Only what really showed is gone back to; a failed item is not.
            if showing { Self.remember(left, in: &back) }
        case .previous:
            if let behind = back.popLast() {
                current = behind
            } else {
                switch spec.order {
                case .sequence:
                    current = neighbour(of: current, by: -1)
                case .shuffle:
                    current = itemBeforeHistory()
                }
            }
            if showing { Self.remember(left, in: &forward) }
        }
        showing = false
        return current
    }

    /// Sequence: the item after (`by` 1) or before (`by` -1) `index` in the rotation. From the
    /// intro, which is no part of the rotation, the first item of it, or the last going back.
    private func neighbour(of index: Int, by step: Int) -> Int {
        let rotation = spec.rotation
        guard !rotation.isEmpty else { return index }
        guard let place = rotation.firstIndex(of: index) else { return step > 0 ? rotation[0] : rotation[rotation.count - 1] }
        return rotation[(place + step + rotation.count) % rotation.count]
    }

    /// Shuffle: `previous` with nothing left to go back to. `position` stays the place in the
    /// round of the newest item that showed (what `next` goes on from once it has come forward
    /// over what `previous` went back), so going back takes an item from before the history:
    /// one the round has not had yet, which counts as had from now on (it moves to the front of
    /// the round, so the round still holds every item once and does not end early); when the
    /// round has had them all, the item before the current one in the round.
    private mutating func itemBeforeHistory() -> Int {
        guard round.count > 1 else { return round.first ?? current }
        if position + 1 < round.count {
            let taken = round.removeLast()
            round.insert(taken, at: 0)
            position += 1
            return taken
        }
        let here = round.firstIndex(of: current) ?? position
        return round[(here - 1 + round.count) % round.count]
    }

    private static func remember(_ index: Int, in list: inout [Int]) {
        list.append(index)
        if list.count > Self.historyLimit { list.removeFirst(list.count - Self.historyLimit) }
    }

    // MARK: Outcomes

    /// The current item shows.
    public mutating func shown() {
        attempts += 1
        failedInARow = 0
        showing = true
        failureList.removeAll { $0.key == spec.items[current].key }
        trimFailures()
    }

    /// The current item could not be shown.
    public mutating func failed(code: String, error: String) {
        attempts += 1
        failedInARow += 1
        showing = false
        let key = spec.items[current].key
        failureList.removeAll { $0.key == key }
        failureList.append(PlaylistFailure(key: key, code: code, error: error, attempt: attempts))
        trimFailures()
    }

    /// The current item showed and was then lost (the display gave up on it). It goes into the
    /// failures with the attempt in which it showed (it is not a new attempt), so that a run of
    /// such losses keeps every item of it in the list.
    public mutating func lostAfterShowing(code: String, error: String) {
        showing = false
        let key = spec.items[current].key
        failureList.removeAll { $0.key == key }
        failureList.append(PlaylistFailure(key: key, code: code, error: error, attempt: attempts))
        trimFailures()
    }

    /// Only the failures of the last `count` attempts are the last round.
    private mutating func trimFailures() {
        let oldest = attempts - count
        failureList.removeAll { $0.attempt <= oldest }
    }

    /// The sound of the items with this key changed while one of them shows (`mute`, the menu):
    /// the item keeps it, as a single wallpaper keeps its saved value, so the next time the
    /// playlist comes to it, and after a restart, it has the sound the owner chose. A client
    /// that sends the playlist again sets it anew. True when an item has the key.
    @discardableResult
    public mutating func setMuted(_ muted: Bool, key: String) -> Bool {
        var found = false
        for index in spec.items.indices where spec.items[index].key == key {
            spec.items[index].muted = muted
            found = true
        }
        return found
    }

    /// The showing wallpaper is no longer on screen (the display shows an error after a failed
    /// round, or nothing).
    public mutating func lost() {
        showing = false
    }

    // MARK: A new list

    /// Shuffle to shuffle with the item that shows kept (at `keptIndex` of the new list): the
    /// round goes on instead of starting again, because a client sends the list again at every
    /// edit. What the round has had stays had (items no longer in the list leave it), the item
    /// that shows is the newest of them, what it has not had keeps its order, and new items are
    /// put among those at random places. Nil when a new round is the right thing (the order was
    /// not shuffle before, or the keys do not match up).
    private mutating func continuedRound(in new: PlaylistSpec, keeping keptIndex: Int) -> (round: [Int], position: Int)? {
        guard spec.order == .shuffle, new.order == .shuffle, round.count == spec.items.count,
              !spec.hasIntro, !new.hasIntro, !spec.mode.followsClock, !new.mode.followsClock,
              round.indices.contains(position) else { return nil }
        // New indices by key, in order, so that a key that is there twice maps one to one.
        var free: [String: [Int]] = [:]
        for (index, item) in new.items.enumerated() where index != keptIndex { free[item.key, default: []].append(index) }
        func take(_ oldIndex: Int) -> Int? {
            let key = spec.items[oldIndex].key
            guard var list = free[key], !list.isEmpty else { return nil }
            let index = list.removeFirst()
            free[key] = list
            return index
        }
        let keptKey = new.items[keptIndex].key
        var had: [Int] = []
        var keptSkipped = false
        for oldIndex in round[...position] {
            // The item that shows is placed last of what was had.
            if !keptSkipped, spec.items[oldIndex].key == keptKey { keptSkipped = true; continue }
            if let index = take(oldIndex) { had.append(index) }
        }
        var ahead: [Int] = []
        for oldIndex in round[(position + 1)...] {
            if !keptSkipped, spec.items[oldIndex].key == keptKey { keptSkipped = true; continue }
            if let index = take(oldIndex) { ahead.append(index) }
        }
        var added = free.values.flatMap { $0 }.sorted()
        added.shuffle(using: &random)
        for index in added {
            ahead.insert(index, at: Int(random.next() % UInt64(ahead.count + 1)))
        }
        let continued = had + [keptIndex] + ahead
        guard continued.count == new.items.count, Set(continued).count == continued.count else { return nil }
        return (continued, had.count)
    }

    /// The same playlist object with a new list and settings (`set-playlist` while it plays).
    /// When the key of the item that shows is in the new list, it stays the current item (its
    /// index follows its place in the list) and `true` is returned: the caller leaves the
    /// wallpaper alone. `start` in the new list wins when it names another item. The time left
    /// until the next change is kept when the schedule is the same.
    public mutating func replace(with new: PlaylistSpec, at reading: PlaylistClockReading, timeZone: TimeZone = .current) -> Bool {
        let keepSchedule = new.hasSameSchedule(as: spec)
        var kept: Int?
        if let key = showingKey, let index = new.items.firstIndex(where: { $0.key == key }), new.start == nil || new.start == index {
            kept = index
        }
        let keys = Set(new.items.map(\.key))
        let oldFailures = failureList.filter { keys.contains($0.key) }
        var continued: (round: [Int], position: Int)?
        if let kept { continued = continuedRound(in: new, keeping: kept) }
        spec = new
        back = []
        forward = []
        failedInARow = 0
        current = kept ?? new.start ?? 0
        showing = kept != nil
        failureList = oldFailures
        attempts = max(attempts, oldFailures.map(\.attempt).max() ?? 0)
        trimFailures()
        if let continued {
            round = continued.round
            position = continued.position
        } else if new.order == .shuffle {
            startRound(beginningWith: current)
        } else {
            round = []
            position = 0
        }
        if keepSchedule {
            schedule.mode = new.mode
        } else {
            schedule = PlaylistSchedule(spec: new, at: reading, timeZone: timeZone)
        }
        if let scheduled = new.scheduledIndex(wall: reading.wall, in: timeZone) {
            if kept == nil {
                // Nothing of the new list shows: it begins with the clock's item, unless the
                // request named a start.
                scheduledHandled = scheduled
                if new.start == nil { current = scheduled }
            } else {
                // The item that shows stays; when the clock names another one, the change is due.
                scheduledHandled = kept == scheduled || new.start != nil ? scheduled : nil
            }
            round = []
            position = 0
        } else {
            scheduledHandled = nil
        }
        return kept != nil
    }
}
