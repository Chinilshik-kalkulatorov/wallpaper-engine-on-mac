import Darwin
import Foundation

// The application's own client for the agent's control socket: JSON lines over a Unix domain
// socket, one request object per line, one reply object per line. It shares no code with the agent
// package. Replies are read leniently: fields this version does not know are ignored and fields it
// knows may be missing, so a newer agent can be talked to.

/// One request line.
public struct AgentRequest: Sendable, Equatable {
    public let name: String
    /// The JSON object as one line, without the trailing newline.
    public let line: String

    public struct EncodingError: Error, Equatable, Sendable, CustomStringConvertible {
        public let description: String
    }

    /// A request with any fields. This is the door for requests that later agents add (user
    /// properties, for example): nothing here has to change for them.
    public init(name: String, fields: [String: Any] = [:]) throws {
        var object = fields
        object["request"] = name
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else {
            throw EncodingError(description: Text.requestNotEncodable(name))
        }
        self.name = name
        self.line = String(decoding: data, as: UTF8.self)
    }

    private init(name: String, plain fields: [String: Any]) {
        var object = fields
        object["request"] = name
        // Only strings, booleans and integers are passed here, so this cannot fail.
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{\"request\":\"status\"}".utf8)
        self.name = name
        self.line = String(decoding: data, as: UTF8.self)
    }

    public static var status: AgentRequest { AgentRequest(name: "status", plain: [:]) }

    /// Asks the agent to have its audio helper ask macOS for the system-audio permission
    /// (increment 6, capability `audio`). The window sends it only on the owner's click.
    public static var audioPermission: AgentRequest { AgentRequest(name: "audio-permission", plain: [:]) }

    /// Show an item folder or a media file. `display` nil means every display.
    public static func set(path: String, display: UInt32?, muted: Bool) -> AgentRequest {
        var fields: [String: Any] = ["path": path, "muted": muted]
        if let display { fields["display"] = Int(display) }
        return AgentRequest(name: "set", plain: fields)
    }

    /// Show an item with the values saved for it: the owner's property values and, for a web
    /// wallpaper, the permission to reach the outside network. Without either this is the plain
    /// `set` of before, byte for byte.
    public static func set(path: String, display: UInt32?, muted: Bool, properties: [String: PropertyValue],
                           allowNetwork: Bool) throws -> AgentRequest {
        var fields: [String: Any] = ["path": path, "muted": muted]
        if let display { fields["display"] = Int(display) }
        if !properties.isEmpty { fields["properties"] = properties.mapValues(\.jsonObject) }
        if allowNetwork { fields["allowNetwork"] = true }
        return try AgentRequest(name: "set", fields: fields)
    }

    /// The `set` of increment 4: the same, plus the playback options the owner saved for the
    /// wallpaper and the scene engine he asked for. The caller leaves `options` empty for an agent
    /// that does not list `options`, and `engine` nil for one that does not list `scene-engines`
    /// (nil also means `auto`, the agent's default); without both this is the `set` of before.
    public static func set(path: String, display: UInt32?, muted: Bool, properties: [String: PropertyValue], allowNetwork: Bool,
                           options: [String: PropertyValue], engine: String?, fade: Double? = nil, resetStorage: Bool = false) throws -> AgentRequest {
        var fields: [String: Any] = ["path": path, "muted": muted]
        if let display { fields["display"] = Int(display) }
        if !properties.isEmpty { fields["properties"] = properties.mapValues(\.jsonObject) }
        if allowNetwork { fields["allowNetwork"] = true }
        if !options.isEmpty { fields["options"] = options.mapValues(\.jsonObject) }
        if let engine, !engine.isEmpty { fields["engine"] = engine }
        // Round 3: «Выцветание» for a change made in the window (capability `set-transition`),
        // and «Сбросить» of a web wallpaper empties its own storage first (`reset-web-storage`).
        if let fade {
            fields["transition"] = "fade"
            fields["transitionSeconds"] = fade
        }
        if resetStorage { fields["resetStorage"] = true }
        return try AgentRequest(name: "set", fields: fields)
    }

    /// Changes playback options of the wallpaper a display shows; only the names given change.
    /// Only for an agent that lists the capability `options`.
    public static func setOptions(_ options: [String: PropertyValue], display: UInt32?) throws -> AgentRequest {
        var fields: [String: Any] = ["options": options.mapValues(\.jsonObject)]
        if let display { fields["display"] = Int(display) }
        return try AgentRequest(name: "set-options", fields: fields)
    }

    /// Puts playback options back to their defaults while the wallpaper runs: JSON `null` for each
    /// name (contract, "Clarifications"; `fps` then follows the rule again). Only for an agent
    /// whose status reports `wallpaper.optionsSet`, the field of the same clarification: an agent
    /// of before that would refuse the `null`.
    public static func resetOptions(_ names: [OptionName], display: UInt32?) throws -> AgentRequest {
        var options: [String: Any] = [:]
        for name in names { options[name.rawValue] = NSNull() }
        var fields: [String: Any] = ["options": options]
        if let display { fields["display"] = Int(display) }
        return try AgentRequest(name: "set-options", fields: fields)
    }

    /// Hands a playlist to the agent, which plays it by itself. Only for an agent that lists the
    /// capability `playlist`.
    public static func setPlaylist(_ playlist: PlaylistRequest, display: UInt32?) throws -> AgentRequest {
        var fields: [String: Any] = ["playlist": playlist.jsonObject]
        if let display { fields["display"] = Int(display) }
        return try AgentRequest(name: "set-playlist", fields: fields)
    }

    /// The next and the previous wallpaper of a display's playlist (capability `playlist`).
    public static func next(display: UInt32?) -> AgentRequest { simple("next", display) }
    public static func previous(display: UInt32?) -> AgentRequest { simple("previous", display) }

    /// Changes rules of the agent; only the names given change (capability `rules`).
    public static func setRules(_ rules: [String: PropertyValue]) throws -> AgentRequest {
        try AgentRequest(name: "set-rules", fields: ["rules": rules.mapValues(\.jsonObject)])
    }

    /// Changes property values of the wallpaper a display shows, while it runs. An agent that
    /// lists capabilities must list `set-properties`.
    public static func setProperties(_ values: [String: PropertyValue], display: UInt32?) throws -> AgentRequest {
        var fields: [String: Any] = ["properties": values.mapValues(\.jsonObject)]
        if let display { fields["display"] = Int(display) }
        return try AgentRequest(name: "set-properties", fields: fields)
    }

    /// `set` once more for the wallpaper a display shows, with another sound choice and nothing
    /// else changed. `set` replaces the property values and the network permission (the agent
    /// falls back to the defaults and to no network), so both travel with the request.
    public static func setAgain(_ wallpaper: WallpaperInfo, path: String, display: UInt32, muted: Bool) throws -> AgentRequest {
        var fields: [String: Any] = ["path": path, "display": Int(display), "muted": muted]
        if !wallpaper.propertyOverrides.isEmpty { fields["properties"] = wallpaper.propertyOverrides.mapValues(\.jsonObject) }
        if wallpaper.allowNetwork == true { fields["allowNetwork"] = true }
        return try AgentRequest(name: "set", fields: fields)
    }

    /// Changes the sound of the wallpaper that is showing, without starting playback over. Only for
    /// an agent whose state lists the capability `mute` (message shapes version 2, increment 3).
    public static func mute(display: UInt32?, muted: Bool) -> AgentRequest {
        var fields: [String: Any] = ["muted": muted]
        if let display { fields["display"] = Int(display) }
        return AgentRequest(name: "mute", plain: fields)
    }

    /// The one slot of the agent that holds what every display shows (increment 11, capability
    /// `snapshot`): `take` when the window opens, `restore` for «Отмена», `drop` for «ОК».
    public enum SnapshotAction: String, Sendable, CaseIterable { case take, restore, drop }

    public static func snapshot(_ action: SnapshotAction) -> AgentRequest {
        AgentRequest(name: "snapshot", plain: ["action": action.rawValue])
    }

    public static func pause(display: UInt32?) -> AgentRequest { simple("pause", display) }
    public static func resume(display: UInt32?) -> AgentRequest { simple("resume", display) }
    public static func stop(display: UInt32?) -> AgentRequest { simple("stop", display) }

    /// Round 2 of increment 11 (capability `stop-play`): Windows «stop» and «play». Playback
    /// stops and the renderer is unloaded while the wallpaper stays chosen; `play` ends that
    /// and a pause.
    public static func stopPlayback(display: UInt32?) -> AgentRequest { simple("stop-playback", display) }
    public static func play(display: UInt32?) -> AgentRequest { simple("play", display) }
    /// Shows the saved wallpapers after a start that skipped the restore (`state.restoreSkipped`):
    /// «ОК» of «Безопасный запуск».
    public static var restore: AgentRequest { AgentRequest(name: "restore", plain: [:]) }

    private static func simple(_ name: String, _ display: UInt32?) -> AgentRequest {
        var fields: [String: Any] = [:]
        if let display { fields["display"] = Int(display) }
        return AgentRequest(name: name, plain: fields)
    }

    /// How long to wait for the reply. `set` answers only when the player is ready, and a remux of
    /// a large file takes minutes (the agent's own limit is 701 s per display).
    ///
    /// A playlist, its next and previous wallpaper and an option that needs the wallpaper loaded
    /// again prepare a wallpaper as `set` does, so they get the same time.
    ///
    /// `audio-permission` waits while macOS shows its question and the owner answers it.
    public var defaultTimeout: TimeInterval {
        if name == "audio-permission" { return 180 }
        // Increment 7: the agent may check the wallpaper the screensaver is to show.
        if name == "set-screensaver" { return 60 }
        return AgentRequest.slowRequests.contains(name) ? 720 : 15
    }

    /// `set-layout` shows the wallpapers of every display again, and `screensaver` `start` may
    /// prepare a wallpaper of its own (increment 7): both as slow as `set`.
    /// `snapshot` `restore` shows what is saved the way a start does (increment 11).
    static let slowRequests: Set<String> = ["set", "set-playlist", "next", "previous", "set-options", "set-layout", "screensaver", "snapshot",
                                            "play", "restore", "profile", "set-app-rules", "reset-web-storage"]
}

/// The playback options of the agent: the six of the increment 4 contract and the eight
/// Wallpaper Engine options of increment 6 (contract "Agent and hosts: Wallpaper Engine's
/// per-wallpaper options").
public enum OptionName: String, Sendable, CaseIterable, Equatable {
    case volume, rate, scaling, background, flip, fps
    case color, brightness, contrast, saturation, hue, filter, filterStrength, parallax
    /// Round 2 of increment 11: «Запись звука», «Позиция», and «Горизонтально», «Вертикально»,
    /// «Увеличить» of the alignment «Свободный».
    case audio, position, panX, panY, zoom

    /// The five of round 2 of increment 11. They have no capability of their own: an agent is
    /// taken to know one when a wallpaper it shows reports it, or, while nothing shows, when it
    /// lists `playlist-modes` (a capability of the same round).
    public static let roundTwo: [OptionName] = [.audio, .position, .panX, .panY, .zoom]
    /// The three sliders of the alignment «Свободный».
    public static let freePlacement: [OptionName] = [.panX, .panY, .zoom]

    /// The six of increment 4: every agent that lists `options` takes them.
    public static let legacy: [OptionName] = [.volume, .rate, .scaling, .background, .flip, .fps]
    /// The eight of increment 6.
    public static let increment6: [OptionName] = [.color, .brightness, .contrast, .saturation, .hue, .filter, .filterStrength, .parallax]
    public var isLegacy: Bool { OptionName.legacy.contains(self) }
    /// The four sliders behind «Показать настройки цвета».
    public static let colourSliders: [OptionName] = [.brightness, .contrast, .saturation, .hue]
    /// The options «Применить ко всем обоям» copies: the increment 6 table plus scaling and flip
    /// (`rate` is in that table too).
    public static let shared: [OptionName] = [.rate, .scaling, .flip, .color, .brightness, .contrast, .saturation, .hue, .filter, .filterStrength, .parallax]
    /// The options the panel shows under «Свойства» (in the order of the Windows version); the
    /// «Сбросить» of that heading puts them back together with the wallpaper's own properties.
    /// Round 2 of increment 11: «Громкость» stands inside «Свойства», as in the Windows version.
    public static let propertySection: [OptionName] = [.volume, .rate, .parallax, .audio, .scaling, .position, .panX, .panY, .zoom, .background,
                                                       .flip, .filter, .filterStrength, .color, .brightness, .saturation, .contrast, .hue]
    /// Our own rows in the closed group at the end of the panel; its «Сбросить» puts back these alone.
    public static let playbackSection: [OptionName] = [.fps]
}

/// What a renderer does with an option for the wallpaper it shows (`wallpaper.optionSupport`).
public enum OptionSupport: String, Sendable, Equatable {
    /// Changed while the wallpaper runs.
    case live
    /// Taken, but the wallpaper is loaded again for it.
    case reload
    /// Not taken at all.
    case none

    /// The options the agent never takes for a kind of wallpaper, whatever display or engine
    /// shows it (docs/02-architecture.md, "Increment 4 as built" and the increment 6 contract): a
    /// web page takes no rate, no scaling, no colour of the bars, no filter and no parallax; a
    /// video no frame-rate limit and no parallax. The agent reports `optionSupport` only for a
    /// wallpaper that shows; for one that does not, the panel takes this, so that a control that
    /// would do nothing is absent before anything shows. What depends on the engine (the
    /// scaling of a scene, its loudness, its filter) is not known in advance and stays open.
    public static func knownNone(_ name: OptionName, kind: ItemKind) -> Bool {
        switch kind {
        case .web: return [.rate, .scaling, .background, .filter, .filterStrength, .parallax, .position, .panX, .panY, .zoom].contains(name)
        case .video: return name == .fps || name == .parallax || name == .audio
        default: return false
        }
    }
}

/// Values of the playback options: what the owner saved for a wallpaper (nil: he did not choose,
/// the agent's default is in force), or what the agent reports as in force.
public struct OptionValues: Sendable, Equatable {
    /// Loudness while not muted, 0 to 1.
    public var volume: Double?
    /// 0.1 to 4 (Wallpaper Engine's «Скорость воспроизведения» 10 to 200 % is 0.1 to 2).
    public var rate: Double?
    /// `fill`, `fit`, `stretch` or `center`.
    public var scaling: String?
    /// "r g b", components 0 to 1: the colour of the bars for `fit` and `center`.
    public var background: String?
    public var flip: Bool?
    /// Frame-rate limit, 10 to 120.
    public var fps: Int?
    /// «Показать настройки цвета»: the four sliders are in force.
    public var color: Bool?
    /// 0 to 100, 50 changes nothing.
    public var brightness: Double?
    public var contrast: Double?
    public var saturation: Double?
    public var hue: Double?
    /// "" (none) or the stem of a colour table of the base files.
    public var filter: String?
    /// 0 to 100.
    public var filterStrength: Double?
    public var parallax: Bool?
    /// Round 2 of increment 11. «Запись звука»: the wallpaper gets the captured sound.
    public var audio: Bool?
    /// «Позиция», 0 to 100 (50 the middle): where the picture sits along the axis on which it
    /// does not match the display, for `fill` and `fit`.
    public var position: Double?
    /// «Горизонтально», «Вертикально» (0 to 100) and «Увеличить» (percent) of `free`.
    public var panX: Double?
    public var panY: Double?
    public var zoom: Double?

    /// In the order of Wallpaper Engine's «Выравнивание»: Заполнить, Заполнение, Центр, Растянуть, Свободный.
    public static let scalings = ["fill", "fit", "center", "stretch", "free"]
    /// What an agent of before round 2 takes.
    public static let legacyScalings = ["fill", "fit", "stretch", "center"]
    /// What the agent takes for «Увеличить» (the library keeps 1 to 1000).
    public static let zoomRange = 10.0...1000.0
    public static let volumeRange = 0.0...1.0
    /// The contract's range of `rate` (increment 6: 0.1 to 4; 0.25 to 4 before).
    public static let rateRange = 0.1...4.0
    /// What an agent of before increment 6 takes (0.5.0 and earlier): it refuses a rate below
    /// 0.25 with `invalid-property`.
    public static let legacyRateRange = 0.25...4.0
    /// What the panel offers: Wallpaper Engine's 10 to 200 %.
    public static let panelRateRange = 0.1...2.0
    public static let fpsRange = 10...120
    /// The four colour sliders and the filter strength.
    public static let percentRange = 0.0...100.0
    /// The default of the rule `fps` when the agent does not report its rules.
    public static let defaultFrameRate = 30

    public init(volume: Double? = nil, rate: Double? = nil, scaling: String? = nil, background: String? = nil, flip: Bool? = nil, fps: Int? = nil,
                color: Bool? = nil, brightness: Double? = nil, contrast: Double? = nil, saturation: Double? = nil, hue: Double? = nil,
                filter: String? = nil, filterStrength: Double? = nil, parallax: Bool? = nil, audio: Bool? = nil, position: Double? = nil,
                panX: Double? = nil, panY: Double? = nil, zoom: Double? = nil) {
        self.audio = audio
        self.position = position
        self.panX = panX
        self.panY = panY
        self.zoom = zoom
        self.volume = volume
        self.rate = rate
        self.scaling = scaling
        self.background = background
        self.flip = flip
        self.fps = fps
        self.color = color
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.hue = hue
        self.filter = filter
        self.filterStrength = filterStrength
        self.parallax = parallax
    }

    public var isEmpty: Bool { OptionName.allCases.allSatisfy { self[$0] == nil } }

    public subscript(name: OptionName) -> PropertyValue? {
        get {
            switch name {
            case .volume: return volume.map { .number($0) }
            case .rate: return rate.map { .number($0) }
            case .scaling: return scaling.map { .string($0) }
            case .background: return background.map { .string($0) }
            case .flip: return flip.map { .bool($0) }
            case .fps: return fps.map { .number(Double($0)) }
            case .color: return color.map { .bool($0) }
            case .brightness: return brightness.map { .number($0) }
            case .contrast: return contrast.map { .number($0) }
            case .saturation: return saturation.map { .number($0) }
            case .hue: return hue.map { .number($0) }
            case .filter: return filter.map { .string($0) }
            case .filterStrength: return filterStrength.map { .number($0) }
            case .parallax: return parallax.map { .bool($0) }
            case .audio: return audio.map { .bool($0) }
            case .position: return position.map { .number($0) }
            case .panX: return panX.map { .number($0) }
            case .panY: return panY.map { .number($0) }
            case .zoom: return zoom.map { .number($0) }
            }
        }
        set {
            // A value that the option does not take leaves it as it was; nil clears it.
            let accepted = newValue.flatMap { OptionValues.accepted(name, $0) }
            if newValue != nil, accepted == nil { return }
            func number() -> Double? { if case .number(let value)? = accepted { return value }; return nil }
            func text() -> String? { if case .string(let value)? = accepted { return value }; return nil }
            func flag() -> Bool? { if case .bool(let value)? = accepted { return value }; return nil }
            switch name {
            case .volume: volume = number()
            case .rate: rate = number()
            case .scaling: scaling = text()
            case .background: background = text()
            case .flip: flip = flag()
            case .fps: fps = number().map { Int($0) }
            case .color: color = flag()
            case .brightness: brightness = number()
            case .contrast: contrast = number()
            case .saturation: saturation = number()
            case .hue: hue = number()
            case .filter: filter = text()
            case .filterStrength: filterStrength = number()
            case .parallax: parallax = flag()
            case .audio: audio = flag()
            case .position: position = number()
            case .panX: panX = number()
            case .panY: panY = number()
            case .zoom: zoom = number()
            }
        }
    }

    /// What goes into a request: the names that have a value.
    public var requestValues: [String: PropertyValue] {
        var result: [String: PropertyValue] = [:]
        for name in OptionName.allCases {
            if let value = self[name] { result[name.rawValue] = value }
        }
        return result
    }

    /// The loudness the agent plays a wallpaper at when a `set` names none.
    public static let agentDefaultVolume = 1.0

    /// The defaults of the contract; `frameRate` is the rule `fps` of the agent. `volume`: the
    /// loudness of a wallpaper without a saved one. The agent's own is 1; the window names its
    /// own default (`SoundDefault`, rule 8 of increment 11: 0.5) in every `set`.
    public static func defaults(frameRate: Int = defaultFrameRate, volume: Double = agentDefaultVolume) -> OptionValues {
        OptionValues(volume: volume, rate: 1, scaling: "fill", background: "0 0 0", flip: false, fps: frameRate,
                     color: false, brightness: 50, contrast: 50, saturation: 50, hue: 50, filter: "", filterStrength: 100, parallax: true,
                     audio: true, position: 50, panX: 50, panY: 50, zoom: 100)
    }

    /// These values with every missing one filled from `other`.
    public func filled(from other: OptionValues) -> OptionValues {
        var result = self
        for name in OptionName.allCases where result[name] == nil { result[name] = other[name] }
        return result
    }

    /// Only the names given; the others nil.
    public func keeping(_ names: [OptionName]) -> OptionValues {
        var result = OptionValues()
        for name in names { result[name] = self[name] }
        return result
    }

    /// Every name but the ones given.
    public func removing(_ names: [OptionName]) -> OptionValues {
        var result = self
        for name in names { result[name] = nil }
        return result
    }

    /// The value as the agent takes it, or nil when it would answer `invalid-property`: a number
    /// is brought into its range (loudness and rate to hundredths, the frame rate and the four
    /// colour sliders and the filter strength to whole numbers), a colour is written as plain
    /// decimals, a scaling must be one of the four, a filter a plain name.
    public static func accepted(_ name: OptionName, _ candidate: PropertyValue) -> PropertyValue? {
        func number(_ range: ClosedRange<Double>, step: Double) -> PropertyValue? {
            guard case .number(let raw) = candidate, raw.isFinite else { return nil }
            let stepped = (raw / step).rounded() * step
            let clean = (stepped * 1_000_000).rounded() / 1_000_000
            return .number(min(max(clean, range.lowerBound), range.upperBound))
        }
        switch name {
        case .volume: return number(volumeRange, step: 0.01)
        case .rate: return number(rateRange, step: 0.01)
        case .fps: return number(Double(fpsRange.lowerBound)...Double(fpsRange.upperBound), step: 1)
        case .brightness, .contrast, .saturation, .hue, .filterStrength, .position, .panX, .panY: return number(percentRange, step: 1)
        case .zoom: return number(zoomRange, step: 1)
        case .scaling:
            guard case .string(let text) = candidate, scalings.contains(text) else { return nil }
            return candidate
        case .background:
            guard case .string(let text) = candidate, let parts = PropertyDescription.colourComponents(text) else { return nil }
            return .string(parts.map(PropertyDescription.numberText).joined(separator: " "))
        case .filter:
            guard case .string(let text) = candidate, ColourTables.isTableName(text) else { return nil }
            return candidate
        case .flip, .color, .parallax, .audio:
            if case .bool = candidate { return candidate }
            return nil
        }
    }
}

/// How a playlist plays: the settings of the agent's `set-playlist` request, as the library keeps
/// them for a playlist.
public struct PlaylistOptions: Sendable, Equatable {
    public enum Order: String, Sendable, CaseIterable { case sequence, shuffle }
    /// `logon`, `daytime` and `weekday` since round 2 of increment 11 (capability `playlist-modes`).
    public enum Mode: String, Sendable, CaseIterable {
        case timer, daily, manual, logon, daytime, weekday
        /// The modes every agent with `playlist` takes.
        public var isLegacy: Bool { self == .timer || self == .daily || self == .manual }
    }
    public enum Transition: String, Sendable, CaseIterable { case none, fade }

    public var order: Order
    public var mode: Mode
    /// Seconds between two changes in the mode `timer`, 10 to 86400.
    public var intervalSeconds: Int
    /// Local times of a change in the mode `daily`, "HH:MM".
    public var times: [String]
    public var transition: Transition
    /// The length of a fade, 0.2 to 5 seconds.
    public var transitionSeconds: Double
    /// Round 2 of increment 11 (capability `playlist-modes`): «Смена обоев по окончании видео»,
    /// «Разрешить смену обоев во время паузы», «Всегда начинать с первых обоев», «Первые обои в
    /// списке воспроизводятся только при запуске».
    public var changeOnVideoEnd = false
    public var changeWhilePaused = false
    public var beginFirst = false
    public var intro = false

    public static let intervalRange = 10...86_400
    public static let transitionRange = 0.2...5.0
    /// The most items an agent of before round 2 takes in one playlist.
    public static let maximumItems = 500
    /// The most items an agent with `playlist-modes` takes, and the most in the mode `weekday`.
    public static let maximumItemsRoundTwo = 1000
    public static let weekdayLimit = 7

    /// True when the playlist needs an agent with `playlist-modes`.
    public var needsPlaylistModes: Bool { !mode.isLegacy || changeOnVideoEnd || changeWhilePaused || beginFirst || intro }

    public init(order: Order = .sequence, mode: Mode = .timer, intervalSeconds: Int = 1800, times: [String] = [],
                transition: Transition = .fade, transitionSeconds: Double = 1) {
        self.order = order
        self.mode = mode
        self.intervalSeconds = intervalSeconds
        self.times = times
        self.transition = transition
        self.transitionSeconds = transitionSeconds
    }
}

/// A playlist as the agent takes it: resolved by the application into paths and settings.
public struct PlaylistRequest: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        /// Returned unchanged in the status: the item key of the library.
        public var key: String
        public var path: String
        public var muted: Bool
        public var properties: [String: PropertyValue]
        public var allowNetwork: Bool
        public var options: [String: PropertyValue]
        public var engine: String?
        /// Mode `daytime`: the share of the day at which this item's part ends; nil for none.
        public var dayEnd: Double?

        public init(key: String, path: String, muted: Bool = true, properties: [String: PropertyValue] = [:], allowNetwork: Bool = false,
                    options: [String: PropertyValue] = [:], engine: String? = nil, dayEnd: Double? = nil) {
            self.dayEnd = dayEnd
            self.key = key
            self.path = path
            self.muted = muted
            self.properties = properties
            self.allowNetwork = allowNetwork
            self.options = options
            self.engine = engine
        }

        var jsonObject: [String: Any] {
            var object: [String: Any] = ["key": key, "path": path, "muted": muted]
            if !properties.isEmpty { object["properties"] = properties.mapValues(\.jsonObject) }
            if allowNetwork { object["allowNetwork"] = true }
            if !options.isEmpty { object["options"] = options.mapValues(\.jsonObject) }
            if let engine, !engine.isEmpty { object["engine"] = engine }
            if let dayEnd { object["dayEnd"] = dayEnd }
            return object
        }
    }

    public var name: String
    public var items: [Item]
    public var options: PlaylistOptions
    /// The index to begin with; nil leaves it to the agent (the item that is showing when its key
    /// is in the new list, otherwise the first).
    public var start: Int?

    public init(name: String, items: [Item], options: PlaylistOptions = PlaylistOptions(), start: Int? = nil) {
        self.name = name
        self.items = items
        self.options = options
        self.start = start
    }

    /// The object of the request. The interval goes with the mode `timer`, the times with `daily`,
    /// the length of the transition with `fade`.
    var jsonObject: [String: Any] {
        var object: [String: Any] = ["name": name, "items": items.map(\.jsonObject), "order": options.order.rawValue,
                                     "mode": options.mode.rawValue, "transition": options.transition.rawValue]
        if options.mode == .timer { object["interval"] = options.intervalSeconds }
        if options.mode == .daily { object["times"] = options.times }
        if options.transition == .fade { object["transitionSeconds"] = options.transitionSeconds }
        if let start { object["start"] = start }
        // Round 2: written only when on, so that an agent of before never sees the names.
        if options.changeOnVideoEnd { object["changeOnVideoEnd"] = true }
        if options.changeWhilePaused { object["changeWhilePaused"] = true }
        if options.beginFirst { object["beginFirst"] = true }
        if options.intro { object["intro"] = true }
        return object
    }
}

/// The playlist a display plays, as the agent reports it (`state.displays[].playlist`).
public struct PlaylistStatus: Sendable, Equatable {
    public struct Failure: Sendable, Equatable {
        public var key: String
        public var code: String?
        public var error: String

        public init(key: String, code: String? = nil, error: String = "") {
            self.key = key
            self.code = code
            self.error = error
        }
    }

    public var name: String
    public var count: Int
    /// The place of the wallpaper that is showing, counted from 0.
    public var index: Int
    /// The key of the item that is showing, as the application gave it.
    public var key: String?
    public var order: String?
    public var mode: String?
    public var interval: Int?
    public var times: [String]
    public var transition: String?
    /// Seconds until the next change; nil in the mode `manual` and from an agent that does not say.
    public var nextChangeSeconds: Double?
    /// The items the last round could not show.
    public var failures: [Failure]
    /// Round 2 (capability `playlist-modes`): false while `next` and `previous` are refused (the
    /// mode `daytime`, a list of one item); nil from an agent that does not say.
    public var canStep: Bool? = nil

    public init(name: String, count: Int, index: Int, key: String? = nil, order: String? = nil, mode: String? = nil, interval: Int? = nil,
                times: [String] = [], transition: String? = nil, nextChangeSeconds: Double? = nil, failures: [Failure] = [],
                canStep: Bool? = nil) {
        self.canStep = canStep
        self.name = name
        self.count = count
        self.index = index
        self.key = key
        self.order = order
        self.mode = mode
        self.interval = interval
        self.times = times
        self.transition = transition
        self.nextChangeSeconds = nextChangeSeconds
        self.failures = failures
    }
}

/// One scene engine of the agent's registry (`state.sceneEngines`), in the order of preference.
public struct SceneEngineInfo: Sendable, Equatable {
    public var name: String
    /// Its host executable was found.
    public var available: Bool
    public var path: String?

    public init(name: String, available: Bool, path: String? = nil) {
        self.name = name
        self.available = available
        self.path = path
    }
}

/// What an engine that was tried before the one that shows the scene reported (`renderer.scene.tried`).
public struct EngineAttempt: Sendable, Equatable {
    public var engine: String
    public var code: String?
    public var error: String

    public init(engine: String, code: String? = nil, error: String = "") {
        self.engine = engine
        self.code = code
        self.error = error
    }
}

/// The rules of the agent (`state.rules`). A name the agent does not report is nil.
public struct AgentRules: Sendable, Equatable {
    /// `keep` or `pause`.
    public var onBattery: String?
    public var lowPowerMode: String?
    /// The default frame-rate limit for scenes and web pages, 10 to 120.
    public var fps: Int?
    /// Scenes are drawn at this share of the display's pixels, 0.5 to 1.
    public var sceneScale: Double?
    public var pauseWhenCovered: Bool?
    /// Clicks on the desktop are passed on to the wallpaper (finishing round of increment 4,
    /// capability `clicks`); nil from an agent that does not report the rule.
    public var clicks: Bool?
    /// Audio response: `on` or `off` (increment 6, capability `audio`); nil from an agent that
    /// does not report the rule.
    public var audio: String?
    /// Round 2 of increment 11: the rules of the capabilities `playback-rules` and `quality`
    /// as the agent reports them, by name (`EngineSetting`). A name the agent does not report
    /// is absent.
    public var more: [String: PropertyValue] = [:]

    public static let scaleRange = 0.5...1.0

    public init(onBattery: String? = nil, lowPowerMode: String? = nil, fps: Int? = nil, sceneScale: Double? = nil, pauseWhenCovered: Bool? = nil,
                clicks: Bool? = nil, audio: String? = nil) {
        self.audio = audio
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
        self.fps = fps
        self.sceneScale = sceneScale
        self.pauseWhenCovered = pauseWhenCovered
        self.clicks = clicks
    }

    /// The names of the contract, in the order of the sheet.
    public enum Name: String, Sendable, CaseIterable {
        case onBattery, lowPowerMode, fps, sceneScale, pauseWhenCovered, clicks, audio

        /// The capability an agent must list, besides `rules`, before this rule is used; nil for
        /// the rules every agent with `rules` has.
        public var capability: String? {
            switch self {
            case .clicks: return "clicks"
            case .audio: return "audio"
            default: return nil
            }
        }
    }

    public subscript(name: Name) -> PropertyValue? {
        switch name {
        case .onBattery: return onBattery.map { .string($0) }
        case .lowPowerMode: return lowPowerMode.map { .string($0) }
        case .fps: return fps.map { .number(Double($0)) }
        case .sceneScale: return sceneScale.map { .number($0) }
        case .pauseWhenCovered: return pauseWhenCovered.map { .bool($0) }
        case .clicks: return clicks.map { .bool($0) }
        case .audio: return audio.map { .string($0) }
        }
    }

    /// Forgets what is reported for one rule: it then reads as a rule the agent does not report.
    public mutating func clear(_ name: Name) {
        switch name {
        case .onBattery: onBattery = nil
        case .lowPowerMode: lowPowerMode = nil
        case .fps: fps = nil
        case .sceneScale: sceneScale = nil
        case .pauseWhenCovered: pauseWhenCovered = nil
        case .clicks: clicks = nil
        case .audio: audio = nil
        }
    }

    /// The value as the agent takes it, or nil when it would refuse it.
    public static func accepted(_ name: Name, _ candidate: PropertyValue) -> PropertyValue? {
        switch name {
        case .onBattery, .lowPowerMode:
            guard case .string(let text) = candidate, text == "keep" || text == "pause" else { return nil }
            return candidate
        case .audio:
            guard case .string(let text) = candidate, text == "on" || text == "off" else { return nil }
            return candidate
        case .fps:
            return OptionValues.accepted(.fps, candidate)
        case .sceneScale:
            guard case .number(let raw) = candidate, raw.isFinite else { return nil }
            let stepped = ((raw * 100).rounded() / 100)
            return .number(min(max(stepped, scaleRange.lowerBound), scaleRange.upperBound))
        case .pauseWhenCovered, .clicks:
            if case .bool = candidate { return candidate }
            return nil
        }
    }
}

/// What one display shows, as far as this version reads it.
public struct WallpaperInfo: Sendable, Equatable {
    /// The path that was given to `set`.
    public var source: String?
    public var kind: String
    public var title: String
    public var muted: Bool?
    public var videoWidth: Int?
    public var videoHeight: Int?
    public var frameRate: Double?
    public var codec: String?
    /// Whether a web wallpaper may reach the network (agent 0.2 and later; nil from older agents).
    public var allowNetwork: Bool? = nil
    /// The user property values set with `set` or `set-properties` (the properties whose `source`
    /// is "override"). Empty when there are none or the agent does not report them.
    public var propertyOverrides: [String: PropertyValue] = [:]
    /// Every property the wallpaper declares, in its own order, with the value in force (agent 0.2
    /// and later). Empty for a wallpaper without properties and from an agent that does not list them.
    public var properties: [PropertyDescription] = []
    /// What a web wallpaper did with the network, as the agent counts it; nil for other kinds.
    public var network: WebNetworkInfo? = nil
    /// The `renderer.scene` block of a scene wallpaper; nil for other kinds and older agents.
    public var scene: SceneInfo? = nil
    /// What the agent had to skip while reading the item (its own words).
    public var issues: [String] = []
    /// Notes of the renderer (its own words): a page that was loaded again, a scene with issues.
    public var notes: [String] = []
    /// The playback options in force (`wallpaper.options`, every name present); nil from an agent
    /// that does not report them.
    public var options: OptionValues? = nil
    /// What the renderer does with each option for this wallpaper; a name the agent does not
    /// report is absent.
    public var optionSupport: [OptionName: OptionSupport] = [:]
    /// The scene engine that was asked for with `set` (`auto` or a name), when the agent says so.
    public var engineRequest: String? = nil
    /// The options that were set explicitly (`wallpaper.optionsSet`); the others are at their
    /// defaults. nil from an agent that does not report it, which also means that it does not take
    /// `null` in `set-options` (both come from the same clarification of the contract).
    public var optionsSet: Set<OptionName>? = nil
    /// The key of the playlist item this wallpaper was set from (`wallpaper.playlistKey`): the
    /// item key of the library for a playlist the application handed over. nil for a wallpaper
    /// that was set on its own and from an agent that does not say.
    public var playlistKey: String? = nil
    /// The wallpaper reads the sound (`wallpaper.readsAudio`, increment 6 capability `audio`): a
    /// scene whose host reported that it reads the audio spectrum, a page that registered an
    /// audio listener. nil from an agent that does not say.
    public var readsAudio: Bool? = nil
    /// Round 2 (capabilities `stop-play` and `playback-rules`): present while playback is stopped
    /// and the renderer unloaded: `user`, or the rules that stop it.
    public var stopped: String? = nil
    /// True while a rule silences the wallpaper although its own switch is on.
    public var mutedByRule: Bool? = nil
}

/// One user property of a wallpaper as the window shows it: what the item declares and the value
/// in force. The agent lists these for a wallpaper that is showing (`wallpaper.properties`); for
/// one that is not, `WallpaperDeclaration` reads the same from the item with WEKit.
public struct PropertyDescription: Sendable, Equatable, Identifiable {
    public struct Option: Sendable, Equatable {
        public var label: String
        public var value: PropertyValue

        public init(label: String, value: PropertyValue) {
            self.label = label
            self.value = value
        }
    }

    public var name: String
    /// The type as Wallpaper Engine names it: `color`, `slider`, `bool`, `combo`, `textinput`,
    /// `text`, `group`, `file`, `directory`, `scenetexture`, `usershortcut`, or an unknown one as written.
    public var type: String
    public var label: String
    /// False for the types no value can be set for yet.
    public var settable: Bool
    public var value: PropertyValue?
    public var defaultValue: PropertyValue?
    /// `default`, `preset` or `override`.
    public var source: String
    public var min: Double?
    public var max: Double?
    public var step: Double?
    /// For a slider: whether it takes fractions (nil from an agent that does not say).
    public var fraction: Bool?
    public var options: [Option]
    /// The display condition the item declares for this property (`PropertyCondition`); nil
    /// for none. The agent's list does not carry it: the window takes it from the item.
    public var condition: String? = nil

    public var id: String { name }

    public init(name: String, type: String, label: String, settable: Bool, value: PropertyValue? = nil,
                defaultValue: PropertyValue? = nil, source: String = "default", min: Double? = nil, max: Double? = nil,
                step: Double? = nil, fraction: Bool? = nil, options: [Option] = []) {
        self.name = name
        self.type = type
        self.label = label
        self.settable = settable
        self.value = Self.typed(value, type: type)
        self.defaultValue = Self.typed(defaultValue, type: type)
        self.source = source
        self.min = min
        self.max = max
        self.step = step
        self.fraction = fraction
        self.options = options
    }

    /// A value in the type its property takes. Real items write the default of a slider or of
    /// a switch as a string now and then (`"value": "150"`, `"value": "true"`; the web page
    /// Corsair-O-Tron of the stock wallpapers does both). Kept as text, the slider had no
    /// number and stood at its left end and the switch was off, while the page played with 150
    /// and with the switch on. Read the way WEKit reads them (`looseDouble`, `looseBool`): a
    /// string that holds a number is that number for a slider; "true", "false", "1", "0",
    /// "yes", "no" and a number are the flag for a switch. Anything else stays as it is.
    public static func typed(_ value: PropertyValue?, type: String) -> PropertyValue? {
        guard let value else { return nil }
        switch (type, value) {
        case ("slider", .string(let text)):
            if let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite { return .number(number) }
        case ("bool", .string(let text)):
            switch text.trimmingCharacters(in: .whitespaces).lowercased() {
            case "true", "1", "yes": return .bool(true)
            case "false", "0", "no": return .bool(false)
            default: break
            }
        case ("bool", .number(let number)):
            return .bool(number != 0)
        default:
            break
        }
        return value
    }

    /// How the window lets the owner change it.
    public enum Control: Sendable, Equatable {
        /// A slider between two ends; `whole` for a slider of whole numbers.
        case slider(min: Double, max: Double, whole: Bool)
        /// A slider that declares no usable range: a number is typed.
        case number(whole: Bool)
        case toggle
        case colour
        case choice
        case text
        /// A label or a group heading: nothing to set.
        case heading
        /// A kind that cannot be edited yet (a file, a folder, a texture, a key, an unknown type,
        /// a choice without options). It is shown, not hidden.
        case notEditable
    }

    public var control: Control {
        switch type {
        case "text", "group": return .heading
        case "bool": return settable ? .toggle : .notEditable
        case "color": return settable ? .colour : .notEditable
        case "textinput": return settable ? .text : .notEditable
        case "combo": return settable && !options.isEmpty ? .choice : .notEditable
        case "slider":
            guard settable else { return .notEditable }
            let whole = fraction == false
            if let min, let max, min.isFinite, max.isFinite, max > min { return .slider(min: min, max: max, whole: whole) }
            return .number(whole: whole)
        default: return .notEditable
        }
    }

    /// The value as the item would take it, or nil when it would be refused: the agent's own rules
    /// (`set-properties`), so that nothing is saved that the agent will not accept. A slider value
    /// is brought into its range and onto its step first; a colour is written as plain decimals.
    ///
    /// The two ends of a slider can always be chosen, also when the range is not a whole number of
    /// steps (0 to 1 in steps of 0.3: the stops are 0, 0.3, 0.6, 0.9 and 1). A slider of whole
    /// numbers whose range holds no whole number (0.5 to 0.9) takes no value at all.
    public func accepted(_ candidate: PropertyValue) -> PropertyValue? {
        switch control {
        case .toggle:
            if case .bool = candidate { return candidate }
            return nil
        case .slider, .number:
            guard case .number(var number) = candidate, number.isFinite else { return nil }
            if let min, number < min { number = min }
            if let max, number > max { number = max }
            if fraction == false {
                number = number.rounded()
                // Rounding must not leave the range of a slider with fractional ends.
                if let min, number < min { number = min.rounded(.up) }
                if let max, number > max { number = max.rounded(.down) }
                guard number == number.rounded() else { return nil }
                // No whole number between the ends: nothing the agent would take.
                if let min, number < min { return nil }
                if let max, number > max { return nil }
            } else if let step, step > 0, step.isFinite {
                let origin = min ?? 0
                let wanted = number
                number = origin + ((number - origin) / step).rounded() * step
                // Removes the noise of the multiplication (0.30000000000000004).
                number = (number * 1_000_000).rounded() / 1_000_000
                // The right end is a stop of its own, whether or not a step lands on it.
                if let max, number > max || abs(wanted - max) < abs(wanted - number) { number = max }
                if let min, number < min { number = min }
            }
            return .number(number)
        case .colour:
            guard case .string(let text) = candidate, let parts = PropertyDescription.colourComponents(text) else { return nil }
            return .string(parts.map(PropertyDescription.numberText).joined(separator: " "))
        case .choice:
            if let exact = options.first(where: { $0.value == candidate }) { return exact.value }
            // The agent falls back to the text of the value: `3` and "3" pick the same option.
            let wanted = candidate.plainText
            return options.first(where: { $0.value.plainText == wanted })?.value
        case .text:
            if case .string = candidate { return candidate }
            return nil
        case .heading, .notEditable:
            return nil
        }
    }

    /// Three numbers from 0 to 1 out of "r g b".
    public static func colourComponents(_ text: String) -> [Double]? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true)
        let numbers = parts.compactMap { Double($0) }
        guard parts.count == 3, numbers.count == 3, numbers.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        return numbers
    }

    /// A number as an author would write it: whole numbers without a fraction, at most six decimals.
    public static func numberText(_ number: Double) -> String {
        if number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        var text = String(format: "%.6f", number)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// What decides how the panel is built: everything but the values.
    public var shape: String {
        let ends = [min, max, step].map { $0.map(PropertyDescription.numberText) ?? "-" }.joined(separator: ",")
        let choices = options.map { $0.label + "=" + $0.value.plainText }.joined(separator: ";")
        return [name, type, label, settable ? "1" : "0", ends, fraction.map { $0 ? "f" : "w" } ?? "?", choices].joined(separator: "|")
    }
}

/// What a web wallpaper did with the network, as the agent counts it (`renderer.web.network`).
public struct WebNetworkInfo: Sendable, Equatable {
    public struct HostCount: Sendable, Equatable {
        public var host: String
        public var count: Int

        public init(host: String, count: Int) {
            self.host = host
            self.count = count
        }
    }

    public var allowed: Bool
    /// Requests the page made that were stopped, and the hosts they were meant for.
    public var blockedRequests: Int
    public var blockedHosts: [HostCount]
    /// Navigations away from the item that were refused.
    public var refusedNavigations: Int
    public var refusedHosts: [HostCount]
    /// Connections that got past the page-level block and ended at the agent's dead end.
    public var strayConnections: Int
    public var strayHosts: [HostCount]

    public init(allowed: Bool, blockedRequests: Int = 0, blockedHosts: [HostCount] = [], refusedNavigations: Int = 0,
                refusedHosts: [HostCount] = [], strayConnections: Int = 0, strayHosts: [HostCount] = []) {
        self.allowed = allowed
        self.blockedRequests = blockedRequests
        self.blockedHosts = blockedHosts
        self.refusedNavigations = refusedNavigations
        self.refusedHosts = refusedHosts
        self.strayConnections = strayConnections
        self.strayHosts = strayHosts
    }

    /// Every host the wallpaper tried to reach, whichever way it was stopped: counts added up, the
    /// most asked-for first, names in order for equal counts.
    public var triedHosts: [HostCount] {
        var counts: [String: Int] = [:]
        for entry in blockedHosts + refusedHosts + strayHosts where !entry.host.isEmpty {
            counts[entry.host, default: 0] += max(0, entry.count)
        }
        return counts.map { HostCount(host: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.host < $1.host }
    }

    public var attempts: Int { blockedRequests + refusedNavigations + strayConnections }
}

/// The scene block of the status (`renderer.scene`, increment 3 contract).
public struct SceneInfo: Sendable, Equatable {
    public var engine: String
    public var engineVersion: String
    /// 0 while no host process runs (it is ended while the wallpaper is not seen).
    public var hostPid: Int32
    public var frames: Int64
    public var fps: Double
    public var gpuMs: Double
    public var footprintBytes: Int64
    /// What is missing or failed in the scene, in the host's words.
    public var issues: [String]
    /// Resource paths the engine found nowhere.
    public var unresolved: [String]
    /// `starting`, `running`, `paused` or `ended`; nil from an agent that does not say.
    public var host: String?
    /// The engines that were tried before this one, and what each reported (increment 4).
    public var tried: [EngineAttempt] = []
    /// The rates this engine plays a scene at (`renderer.scene.minimumRate`, `maximumRate`);
    /// nil when the agent does not say.
    public var minimumRate: Double? = nil
    public var maximumRate: Double? = nil
    /// What the agent found by looking at the frames (`renderer.scene.picture`, capability
    /// `picture-check`): `unchecked`, `ok` or `blank`; nil from an agent that does not look.
    public var picture: String? = nil
    /// The one colour of a blank picture, "r g b" with components 0 to 255.
    public var pictureColour: String? = nil

    /// True when the scene loaded and every frame the agent looked at was one flat colour.
    public var isBlank: Bool { picture == "blank" }

    /// The rates `set-options` may ask for with this engine: the contract's range narrowed to
    /// what the engine plays. nil when the engine names no limits (or names nonsense).
    public var rateLimits: ClosedRange<Double>? {
        guard minimumRate != nil || maximumRate != nil else { return nil }
        let low = max(OptionValues.rateRange.lowerBound, minimumRate ?? OptionValues.rateRange.lowerBound)
        let high = min(OptionValues.rateRange.upperBound, maximumRate ?? OptionValues.rateRange.upperBound)
        guard low.isFinite, high.isFinite, low < high else { return nil }
        return low...high
    }

    public init(engine: String, engineVersion: String = "", hostPid: Int32 = 0, frames: Int64 = 0, fps: Double = 0, gpuMs: Double = 0,
                footprintBytes: Int64 = 0, issues: [String] = [], unresolved: [String] = [], host: String? = nil, tried: [EngineAttempt] = []) {
        self.tried = tried
        self.engine = engine
        self.engineVersion = engineVersion
        self.hostPid = hostPid
        self.frames = frames
        self.fps = fps
        self.gpuMs = gpuMs
        self.footprintBytes = footprintBytes
        self.issues = issues
        self.unresolved = unresolved
        self.host = host
    }
}

/// The value of a user property as the protocol carries it: true or false, a number or a string.
public enum PropertyValue: Sendable, Equatable {
    case bool(Bool)
    case number(Double)
    case string(String)

    public init?(json: Any?) {
        if let flag = Lenient.bool(json) {
            self = .bool(flag)
        } else if let number = Lenient.double(json) {
            self = .number(number)
        } else if let text = json as? String {
            self = .string(text)
        } else {
            return nil
        }
    }

    /// The value as plain text: `true`, `2.5`, the string itself.
    public var plainText: String {
        switch self {
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return PropertyDescription.numberText(value)
        case .string(let value): return value
        }
    }

    /// For `JSONSerialization`.
    public var jsonObject: Any {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        }
    }
}

public struct DisplayInfo: Sendable, Equatable, Identifiable {
    /// CGDirectDisplayID.
    public var id: UInt32
    public var name: String
    public var pointWidth: Int?
    public var pointHeight: Int?
    public var playing: Bool
    /// Why playback is held, in the agent's words: user, occluded, locked, display-asleep, ...
    public var pauseReasons: [String]
    public var wallpaper: WallpaperInfo?
    public var error: String?
    /// The playlist this display plays; nil when it plays none or the agent has no playlists.
    public var playlist: PlaylistStatus? = nil
    /// Increment 7 (capability `layout`): the display's UUID, its place in the global
    /// arrangement in points, its size in pixels, and whether it is the main and the built-in
    /// display. nil from an agent that does not say.
    public var uuid: String? = nil
    public var frame: DisplayFrame? = nil
    public var pixels: PixelSize? = nil
    public var isMain: Bool? = nil
    public var isBuiltin: Bool? = nil

    public var isPausedByUser: Bool { pauseReasons.contains("user") }
}

public struct AgentSnapshot: Sendable, Equatable {
    public var version: Int?
    public var pid: Int32?
    public var footprintBytes: Int64?
    public var uptimeSeconds: Double?
    public var displays: [DisplayInfo]
    /// What this agent really does, in its own names (`video`, `web`, `scene`, `mute`, ...); nil
    /// from an agent that does not say. A feature whose name is absent is not used.
    public var capabilities: [String]?
    /// Present when this start of the agent did not restore the saved wallpaper: the agent's reason
    /// (it ended abnormally twice in a row right after starting).
    public var restoreSkipped: String?
    /// The scene engines the agent knows, in its order of preference (capability `scene-engines`).
    public var sceneEngines: [SceneEngineInfo] = []
    /// The rules of the agent (capability `rules`); nil from an agent that reports none.
    public var rules: AgentRules? = nil
    /// The name of the window level the agent uses (`state.level`): `desktop`, `below-icons`, or
    /// `desktop-2 (test hook)` for an agent whose windows sit below the desktop picture, where
    /// nobody sees them. nil from an agent that does not say.
    public var level: String? = nil
    /// `state.audio` (increment 6, capability `audio`); nil from an agent that does not report it.
    public var audio: AudioStatus? = nil
    /// `state.layout` (increment 7, capability `layout`) as the agent words it: `separate`,
    /// `clone` or `span`; nil from an agent that does not report it.
    public var layout: String? = nil
    /// `state.screensaver` (increment 7, capability `screensaver`); nil from an agent that does
    /// not report it.
    public var screensaver: ScreensaverStatus? = nil
    /// `state.steamRow` (increment 11, capability `steam-row`); nil from an agent that does not
    /// report it.
    public var steamRow: SteamRowStatus? = nil
    /// `state.snapshot` (increment 11, capability `snapshot`): present while the agent holds one.
    public var heldSnapshot: HeldSnapshot? = nil
    /// Round 2 (capability `playback-rules`): the agent knows that the window application runs.
    public var windowAppOpen: Bool? = nil
    /// `state.catalogue` (capability `catalogue`): what the agent read of `agent-catalog.json`.
    public var catalogue: CatalogueStatus? = nil
    /// Round 3 (RoundThreeAgent.swift): how many application rules the agent holds, the one that
    /// holds now, the hot keys with whether each is registered and who registers them, and the
    /// profiles it can load by name. nil from an agent that does not report them.
    public var appRuleCount: Int? = nil
    public var activeAppRule: ActiveAppRuleStatus? = nil
    public var hotkeys: [HotkeyStatus]? = nil
    public var hotkeyRegistrar: String? = nil
    public var profiles: [ProfileStatus]? = nil

    public init(version: Int? = nil, pid: Int32? = nil, footprintBytes: Int64? = nil, uptimeSeconds: Double? = nil,
                displays: [DisplayInfo] = [], capabilities: [String]? = nil, restoreSkipped: String? = nil,
                sceneEngines: [SceneEngineInfo] = [], rules: AgentRules? = nil) {
        self.version = version
        self.pid = pid
        self.footprintBytes = footprintBytes
        self.uptimeSeconds = uptimeSeconds
        self.displays = displays
        self.capabilities = capabilities
        self.restoreSkipped = restoreSkipped
        self.sceneEngines = sceneEngines
        self.rules = rules
    }

    public func can(_ capability: String) -> Bool { capabilities?.contains(capability) ?? false }

    /// Whether property values can be changed while the wallpaper runs. An agent that lists what
    /// it can do must list `set-properties`; one that lists nothing (0.2) has the request since
    /// version 2 of the message shapes.
    public var canSetProperties: Bool {
        if let capabilities { return capabilities.contains("set-properties") }
        return (version ?? 0) >= 2
    }

    /// Whether this agent takes a playback option at all. The six of increment 4 come with
    /// `options`. The eight of increment 6 extend that capability without a name of their own
    /// (contract, "capability `options`, extended"), so an agent is taken to know one when a
    /// wallpaper it shows reports it in `options` or `optionSupport` (the contract has every name
    /// present there), or, while nothing shows that could tell, when it lists `audio`, the
    /// capability of the same contract. An agent of before knows none of them, and none is ever
    /// sent to it.
    ///
    /// The fallback on `audio` can be wrong for an agent that lists `audio` but not the eight
    /// (none was released; the first stage of the increment 6 agent was one). What such an agent
    /// refuses is caught where it matters: a `set` or `set-playlist` refused with `bad-request`
    /// "unknown option" is sent once more without the eight (`AppModel.refusedUnknownOption`).
    public func knows(_ option: OptionName) -> Bool {
        guard can("options") else { return false }
        if option.isLegacy { return true }
        let reports = displays.compactMap(\.wallpaper).filter { $0.options != nil || !$0.optionSupport.isEmpty }
        if !reports.isEmpty {
            return reports.contains { $0.optionSupport[option] != nil || $0.options?[option] != nil }
        }
        // Round 2: the five have no capability of their own; `playlist-modes` came with them.
        if OptionName.roundTwo.contains(option) { return can("playlist-modes") }
        return can("audio")
    }

    /// Whether this agent takes the options of increment 6, which came with the rate down to 0.1
    /// (an agent of before takes 0.25 to 4 and refuses the rest with `invalid-property`).
    public var takesEngineOptions: Bool { knows(.color) }

    /// The rates this agent takes.
    public var rateRange: ClosedRange<Double> { takesEngineOptions ? OptionValues.rateRange : OptionValues.legacyRateRange }
}

/// The single reply to a request.
public struct AgentReply: Sendable, Equatable {
    public let ok: Bool
    /// The agent's own words when `ok` is false.
    public let error: String?
    public let state: AgentSnapshot?
    /// The stable code of a failure (`assets-missing`, `unsupported-kind`, ...); nil from an
    /// agent that sends none. The text stays what is shown.
    public let code: String?
    /// The reply's own `permission` field (the outcome of `audio-permission`, increment 6), when
    /// it carries one of the four words.
    public let permissionField: String?

    public init(ok: Bool, error: String?, state: AgentSnapshot?, code: String? = nil, permission: String? = nil) {
        self.ok = ok
        self.error = error
        self.state = state
        self.code = code
        self.permissionField = permission
    }

    /// Reads one reply line. Throws only when the line is not a JSON object with a boolean `ok`.
    public static func parse(line: String) throws -> AgentReply {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(line.utf8), options: []),
              let object = parsed as? [String: Any] else {
            throw AgentClientError.malformedReply(Text.replyNotJSON)
        }
        guard let ok = Lenient.bool(object["ok"]) else {
            throw AgentClientError.malformedReply(Text.replyWithoutOK)
        }
        let error = object["error"] as? String
        let state = (object["state"] as? [String: Any]).map(snapshot(from:))
        let permission = (object["permission"] as? String).flatMap { AudioStatus.permissions.contains($0) ? $0 : nil }
        return AgentReply(ok: ok, error: error, state: state, code: object["code"] as? String, permission: permission)
    }

    /// The overridden values out of the agent's list of declared properties.
    static func overrides(_ raw: Any?) -> [String: PropertyValue] {
        var result: [String: PropertyValue] = [:]
        for case let property as [String: Any] in raw as? [Any] ?? [] {
            guard let name = property["name"] as? String, !name.isEmpty, property["source"] as? String == "override",
                  Lenient.bool(property["settable"]) != false, let value = PropertyValue(json: property["value"]) else { continue }
            result[name] = value
        }
        return result
    }

    /// The agent's list of declared properties.
    static func properties(_ raw: Any?) -> [PropertyDescription] {
        var result: [PropertyDescription] = []
        for case let property as [String: Any] in raw as? [Any] ?? [] {
            guard let name = property["name"] as? String, !name.isEmpty else { continue }
            let options = (property["options"] as? [Any] ?? []).compactMap { entry -> PropertyDescription.Option? in
                guard let option = entry as? [String: Any], let value = PropertyValue(json: option["value"]) else { return nil }
                return PropertyDescription.Option(label: Text.propertyLabel(DisplayText.plainLabel(option["label"] as? String ?? value.plainText)), value: value)
            }
            // Never a raw key of Wallpaper Engine's interface (`Text.propertyLabel`).
            let label = Text.propertyLabel(DisplayText.plainLabel(property["label"] as? String ?? name), fallback: name)
            result.append(PropertyDescription(
                name: name, type: (property["type"] as? String ?? "unknown").lowercased(), label: label.isEmpty ? name : label,
                settable: Lenient.bool(property["settable"]) ?? false, value: PropertyValue(json: property["value"]),
                defaultValue: PropertyValue(json: property["defaultValue"]), source: property["source"] as? String ?? "default",
                min: Lenient.double(property["min"]), max: Lenient.double(property["max"]), step: Lenient.double(property["step"]),
                fraction: Lenient.bool(property["fraction"]), options: options))
        }
        return result
    }

    static func hostCounts(_ raw: Any?) -> [WebNetworkInfo.HostCount] {
        (raw as? [Any] ?? []).compactMap { entry in
            guard let object = entry as? [String: Any], let host = object["host"] as? String else { return nil }
            return WebNetworkInfo.HostCount(host: DisplayText.clean(host, limit: 120), count: Lenient.int(object["count"]).map(Int.init) ?? 0)
        }
    }

    static func network(_ raw: Any?) -> WebNetworkInfo? {
        guard let object = raw as? [String: Any], let allowed = Lenient.bool(object["allowed"]) else { return nil }
        return WebNetworkInfo(allowed: allowed,
                              blockedRequests: Lenient.int(object["blockedRequests"]).map(Int.init) ?? 0,
                              blockedHosts: hostCounts(object["blockedHosts"]),
                              refusedNavigations: Lenient.int(object["refusedNavigations"]).map(Int.init) ?? 0,
                              refusedHosts: hostCounts(object["refusedHosts"]),
                              strayConnections: Lenient.int(object["strayConnections"]).map(Int.init) ?? 0,
                              strayHosts: hostCounts(object["strayHosts"]))
    }

    static func strings(_ raw: Any?, limit: Int = 60) -> [String] {
        (raw as? [Any] ?? []).prefix(limit).compactMap { ($0 as? String).map { DisplayText.clean($0, limit: 300) } }.filter { !$0.isEmpty }
    }

    /// `wallpaper.options`: the values in force. A value this version cannot read is left out.
    static func options(_ raw: Any?) -> OptionValues? {
        guard let object = raw as? [String: Any] else { return nil }
        var values = OptionValues()
        if let volume = Lenient.double(object["volume"]) { values.volume = volume }
        if let rate = Lenient.double(object["rate"]) { values.rate = rate }
        if let scaling = object["scaling"] as? String { values.scaling = DisplayText.clean(scaling, limit: 20) }
        if let background = object["background"] as? String, PropertyDescription.colourComponents(background) != nil { values.background = background }
        if let flip = Lenient.bool(object["flip"]) { values.flip = flip }
        if let fps = Lenient.double(object["fps"]), fps >= 1, fps <= 1000 { values.fps = Int(fps.rounded()) }
        // Increment 6: Wallpaper Engine's options. A value of another type is left out.
        if let color = Lenient.bool(object["color"]) { values.color = color }
        if let parallax = Lenient.bool(object["parallax"]) { values.parallax = parallax }
        for name in [OptionName.brightness, .contrast, .saturation, .hue, .filterStrength] {
            if let number = Lenient.double(object[name.rawValue]), number.isFinite { values[name] = .number(number) }
        }
        if let filter = object["filter"] as? String, ColourTables.isTableName(filter) { values.filter = filter }
        // Round 2 of increment 11.
        if let audio = Lenient.bool(object["audio"]) { values.audio = audio }
        for name in [OptionName.position, .panX, .panY, .zoom] {
            if let number = Lenient.double(object[name.rawValue]), number.isFinite { values[name] = .number(number) }
        }
        return values
    }

    /// `wallpaper.optionSupport`. A word this version does not know leaves the name out.
    static func optionSupport(_ raw: Any?) -> [OptionName: OptionSupport] {
        var result: [OptionName: OptionSupport] = [:]
        for (key, value) in raw as? [String: Any] ?? [:] {
            guard let name = OptionName(rawValue: key), let word = value as? String, let support = OptionSupport(rawValue: word) else { continue }
            result[name] = support
        }
        return result
    }

    static func attempts(_ raw: Any?) -> [EngineAttempt] {
        (raw as? [Any] ?? []).prefix(8).compactMap { entry in
            guard let object = entry as? [String: Any], let engine = object["engine"] as? String else { return nil }
            return EngineAttempt(engine: DisplayText.clean(engine, limit: 40), code: object["code"] as? String,
                                 error: DisplayText.clean(object["error"] as? String ?? "", limit: 400))
        }
    }

    static func sceneEngines(_ raw: Any?) -> [SceneEngineInfo] {
        (raw as? [Any] ?? []).prefix(16).compactMap { entry in
            guard let object = entry as? [String: Any], let name = object["name"] as? String, !name.isEmpty else { return nil }
            return SceneEngineInfo(name: DisplayText.clean(name, limit: 40), available: Lenient.bool(object["available"]) ?? false,
                                   path: object["path"] as? String)
        }
    }

    static func rules(_ raw: Any?) -> AgentRules? {
        guard let object = raw as? [String: Any] else { return nil }
        var rules = AgentRules(onBattery: object["onBattery"] as? String, lowPowerMode: object["lowPowerMode"] as? String,
                          fps: Lenient.double(object["fps"]).flatMap { $0 >= 1 && $0 <= 1000 ? Int($0.rounded()) : nil },
                          sceneScale: Lenient.double(object["sceneScale"]), pauseWhenCovered: Lenient.bool(object["pauseWhenCovered"]),
                          clicks: Lenient.bool(object["clicks"]),
                          audio: (object["audio"] as? String).flatMap { $0 == "on" || $0 == "off" ? $0 : nil })
        // Round 2: a value of another type than the rule takes is left out.
        for setting in EngineSetting.allCases where setting.isRoundTwo {
            if let value = setting.read(object[setting.rawValue]) { rules.more[setting.rawValue] = value }
        }
        return rules
    }

    static func playlist(_ raw: Any?) -> PlaylistStatus? {
        guard let object = raw as? [String: Any], let name = object["name"] as? String else { return nil }
        let failures = (object["failures"] as? [Any] ?? []).prefix(500).compactMap { entry -> PlaylistStatus.Failure? in
            guard let failure = entry as? [String: Any], let key = failure["key"] as? String else { return nil }
            return PlaylistStatus.Failure(key: key, code: failure["code"] as? String, error: DisplayText.clean(failure["error"] as? String ?? "", limit: 400))
        }
        return PlaylistStatus(name: DisplayText.clean(name, limit: 200),
                              count: Lenient.int(object["count"]).map(Int.init) ?? 0,
                              index: Lenient.int(object["index"]).map(Int.init) ?? 0,
                              key: object["key"] as? String,
                              order: object["order"] as? String, mode: object["mode"] as? String,
                              interval: Lenient.int(object["interval"]).map(Int.init),
                              times: strings(object["times"], limit: 100),
                              transition: object["transition"] as? String,
                              nextChangeSeconds: Lenient.double(object["nextChangeSeconds"]),
                              failures: Array(failures), canStep: Lenient.bool(object["canStep"]))
    }

    static func scene(_ raw: Any?) -> SceneInfo? {
        guard let object = raw as? [String: Any], let engine = object["engine"] as? String else { return nil }
        var info = sceneBlock(object, engine: engine)
        info.tried = attempts(object["tried"])
        func rate(_ key: String) -> Double? { Lenient.double(object[key]).flatMap { $0.isFinite && $0 > 0 && $0 <= 1000 ? $0 : nil } }
        info.minimumRate = rate("minimumRate")
        info.maximumRate = rate("maximumRate")
        if let picture = object["picture"] as? String, ["unchecked", "ok", "blank"].contains(picture) { info.picture = picture }
        // Three numbers from 0 to 255, or nothing: the text is shown.
        if let colour = object["pictureColour"] as? String {
            let parts = colour.split(separator: " ")
            if parts.count == 3, parts.allSatisfy({ UInt8($0) != nil }) { info.pictureColour = parts.joined(separator: " ") }
        }
        return info
    }

    private static func sceneBlock(_ object: [String: Any], engine: String) -> SceneInfo {
        return SceneInfo(engine: DisplayText.clean(engine, limit: 40),
                         engineVersion: DisplayText.clean(object["engineVersion"] as? String ?? "", limit: 60),
                         hostPid: Lenient.int(object["hostPid"]).flatMap { Int32(exactly: $0) } ?? 0,
                         frames: Lenient.int(object["frames"]) ?? 0,
                         fps: Lenient.double(object["fps"]) ?? 0,
                         gpuMs: Lenient.double(object["gpuMs"]) ?? 0,
                         footprintBytes: Lenient.int(object["footprintBytes"]) ?? 0,
                         issues: strings(object["issues"]), unresolved: strings(object["unresolved"]),
                         host: object["host"] as? String)
    }

    static func snapshot(from object: [String: Any]) -> AgentSnapshot {
        let process = object["process"] as? [String: Any] ?? [:]
        let displays = (object["displays"] as? [Any] ?? []).compactMap { entry -> DisplayInfo? in
            guard let display = entry as? [String: Any], let id = Lenient.int(display["id"]),
                  id >= 0, id <= Int64(UInt32.max) else { return nil }
            let wallpaper = (display["wallpaper"] as? [String: Any]).map { item -> WallpaperInfo in
                var info = wallpaperBase(item)
                info.options = options(item["options"])
                info.optionSupport = optionSupport(item["optionSupport"])
                info.engineRequest = (item["engine"] as? String).map { DisplayText.clean($0, limit: 40) }
                info.optionsSet = (item["optionsSet"] as? [Any]).map { Set($0.compactMap { ($0 as? String).flatMap(OptionName.init(rawValue:)) }) }
                info.playlistKey = (item["playlistKey"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                info.readsAudio = Lenient.bool(item["readsAudio"])
                info.stopped = (item["stopped"] as? String).map { DisplayText.clean($0, limit: 120) }.flatMap { $0.isEmpty ? nil : $0 }
                info.mutedByRule = Lenient.bool(item["mutedByRule"])
                return info
            }
            var info = DisplayInfo(id: UInt32(id),
                                   name: display["name"] as? String ?? "",
                                   pointWidth: Lenient.int(display["pointWidth"]).map(Int.init),
                                   pointHeight: Lenient.int(display["pointHeight"]).map(Int.init),
                                   playing: Lenient.bool(display["playing"]) ?? false,
                                   pauseReasons: (display["pauseReasons"] as? [Any] ?? []).compactMap { $0 as? String },
                                   wallpaper: wallpaper,
                                   error: display["error"] as? String)
            info.playlist = playlist(display["playlist"])
            // Increment 7.
            info.uuid = (display["uuid"] as? String).map { DisplayText.clean($0, limit: 80) }.flatMap { $0.isEmpty ? nil : $0 }
            info.frame = DisplayFrame.parse(display["frame"])
            info.pixels = PixelSize.parse(display["pixels"])
            info.isMain = Lenient.bool(display["main"])
            info.isBuiltin = Lenient.bool(display["builtin"])
            return info
        }
        var snapshot = AgentSnapshot(version: Lenient.int(object["version"]).map(Int.init),
                                     pid: Lenient.int(object["pid"]).flatMap { Int32(exactly: $0) },
                                     footprintBytes: Lenient.int(process["footprintBytes"]),
                                     uptimeSeconds: Lenient.double(process["uptimeSeconds"]),
                                     displays: displays,
                                     capabilities: (object["capabilities"] as? [Any]).map { $0.compactMap { $0 as? String } },
                                     restoreSkipped: (object["restoreSkipped"] as? String).map { DisplayText.clean($0, limit: 400) },
                                     sceneEngines: sceneEngines(object["sceneEngines"]),
                                     rules: rules(object["rules"]))
        snapshot.level = (object["level"] as? String).map { DisplayText.clean($0, limit: 60) }
        snapshot.audio = AudioStatus.parse(object["audio"])
        snapshot.layout = (object["layout"] as? String).map { DisplayText.clean($0, limit: 20) }
        snapshot.screensaver = ScreensaverStatus.parse(object["screensaver"])
        snapshot.steamRow = SteamRowStatus.parse(object["steamRow"])
        snapshot.heldSnapshot = HeldSnapshot.parse(object["snapshot"])
        snapshot.windowAppOpen = Lenient.bool(object["windowAppOpen"])
        snapshot.catalogue = CatalogueStatus.parse(object["catalogue"])
        snapshot.readRoundThree(object)
        return snapshot
    }

    private static func wallpaperBase(_ item: [String: Any]) -> WallpaperInfo {
        return WallpaperInfo(source: item["source"] as? String,
              kind: item["kind"] as? String ?? "",
              title: item["title"] as? String ?? "",
              muted: Lenient.bool(item["muted"]),
              videoWidth: Lenient.int(item["videoWidth"]).map(Int.init),
              videoHeight: Lenient.int(item["videoHeight"]).map(Int.init),
              frameRate: Lenient.double(item["frameRate"]),
              codec: item["codec"] as? String,
              allowNetwork: Lenient.bool(item["allowNetwork"]),
              propertyOverrides: overrides(item["properties"]),
              properties: properties(item["properties"]),
              network: network(((item["renderer"] as? [String: Any])?["web"] as? [String: Any])?["network"]),
              scene: scene((item["renderer"] as? [String: Any])?["scene"]),
              issues: strings(item["issues"]),
              notes: strings((item["renderer"] as? [String: Any])?["notes"]))
    }
}

/// Typed reads from `JSONSerialization` output that never trap on an unexpected type.
enum Lenient {
    static func isBoolean(_ number: NSNumber) -> Bool { CFGetTypeID(number) == CFBooleanGetTypeID() }

    static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, isBoolean(number) else { return nil }
        return number.boolValue
    }

    static func double(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        let result = number.doubleValue
        return result.isFinite ? result : nil
    }

    static func int(_ value: Any?) -> Int64? {
        guard let number = double(value), number.rounded() == number, abs(number) < 9.0e15 else { return nil }
        return Int64(number)
    }
}

public enum AgentClientError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Nothing listens on the socket.
    case notRunning(socketPath: String)
    case pathTooLong(String)
    case system(operation: String, code: Int32)
    case timedOut(seconds: Double)
    case closedWithoutReply
    case replyTooLarge
    case malformedReply(String)

    public var description: String {
        switch self {
        case .notRunning: return Text.agentNotRunningError
        case .pathTooLong(let path): return Text.socketPathTooLong(path)
        case .system(let operation, let code): return Text.socketSystemError(operation, String(cString: strerror(code)))
        case .timedOut(let seconds): return Text.agentTimedOut(seconds)
        case .closedWithoutReply: return Text.agentClosedWithoutReply
        case .replyTooLarge: return Text.agentReplyTooLarge
        case .malformedReply(let reason): return Text.agentMalformedReply(reason)
        }
    }

    public var meansNotRunning: Bool {
        if case .notRunning = self { return true }
        return false
    }
}

/// Anything that can carry a request to the agent and bring the reply back. Blocking; called off
/// the main thread.
public protocol AgentTransport: Sendable {
    func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply
}

/// The real transport: one connection per request.
public struct SocketAgentClient: AgentTransport {
    public let socketPath: String
    /// Largest accepted reply line, in bytes.
    public static let maxReplyBytes = 4 << 20

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    public func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply {
        try AgentReply.parse(line: roundTrip(line: request.line, timeout: timeout))
    }

    /// Sends one line and returns the first line that comes back. `timeout` bounds the whole
    /// exchange, not each read: a peer that sends its reply a byte at a time still ends in
    /// `timedOut` when the time is up.
    public func roundTrip(line: String, timeout: TimeInterval) throws -> String {
        let descriptor = try connect()
        defer { close(descriptor) }
        let bounded = timeout.isFinite ? min(max(timeout, 0.05), 86_400) : 86_400
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(bounded * 1_000_000_000)
        // Non-blocking from here on: no single read or write can outlast the deadline.
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw AgentClientError.system(operation: "fcntl", code: errno)
        }

        let bytes = Array((line.replacingOccurrences(of: "\n", with: " ") + "\n").utf8)
        var offset = 0
        while offset < bytes.count {
            try wait(descriptor, for: Int16(POLLOUT), until: deadline, timeout: bounded)
            let written = bytes.withUnsafeBytes { raw in
                write(descriptor, raw.baseAddress.map { $0 + offset }, bytes.count - offset)
            }
            if written < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                throw AgentClientError.system(operation: "write", code: errno)
            }
            offset += written
        }

        var received = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            try wait(descriptor, for: Int16(POLLIN), until: deadline, timeout: bounded)
            let count = buffer.withUnsafeMutableBytes { raw in read(descriptor, raw.baseAddress, raw.count) }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                throw AgentClientError.system(operation: "read", code: errno)
            }
            if count == 0 { throw AgentClientError.closedWithoutReply }
            received.append(contentsOf: buffer[0..<count])
            if let newline = received.firstIndex(of: 0x0A) {
                return String(decoding: received[0..<newline], as: UTF8.self)
            }
            if received.count > Self.maxReplyBytes { throw AgentClientError.replyTooLarge }
        }
    }

    /// Waits until the socket is ready for `events` or the deadline has passed (then `timedOut`).
    /// A hang-up or an error counts as ready: the following read or write reports it.
    private func wait(_ descriptor: Int32, for events: Int16, until deadline: UInt64, timeout: TimeInterval) throws {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { throw AgentClientError.timedOut(seconds: timeout) }
            let milliseconds = Int32(min((deadline - now + 999_999) / 1_000_000, UInt64(Int32.max)))
            var entry = pollfd(fd: descriptor, events: events, revents: 0)
            let result = poll(&entry, 1, milliseconds)
            if result > 0 { return }
            if result == 0 { continue }  // the loop decides whether the deadline has passed
            if errno == EINTR { continue }
            throw AgentClientError.system(operation: "poll", code: errno)
        }
    }

    /// "Connection refused" means either that nobody listens (a socket file left by a killed
    /// agent) or that the accept queue is full for a moment; a few short retries tell them apart.
    private func connect() throws -> Int32 {
        var address = sockaddr_un()
        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard !pathBytes.isEmpty, pathBytes.count < capacity else { throw AgentClientError.pathTooLong(socketPath) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        var attempt = 0
        while true {
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { throw AgentClientError.system(operation: "socket", code: errno) }
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
            var one: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { rebound in
                    Darwin.connect(descriptor, rebound, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if result == 0 { return descriptor }
            let code = errno
            close(descriptor)
            if code == EINTR { continue }
            if code == ECONNREFUSED, attempt < 5 {
                attempt += 1
                usleep(40_000)
                continue
            }
            if code == ENOENT || code == ECONNREFUSED || code == ENOTSOCK || code == ENOTDIR {
                throw AgentClientError.notRunning(socketPath: socketPath)
            }
            throw AgentClientError.system(operation: "connect", code: code)
        }
    }
}
