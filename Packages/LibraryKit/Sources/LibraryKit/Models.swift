import Foundation
import WEKit

/// Where the files of the library live.
///
/// ```
/// <root>/library.sqlite
/// <root>/items/<item key>/          imported items, each a folder with project.json
/// <root>/base/assets/               the Wallpaper Engine assets folder
/// <root>/base/projects/             the stock wallpapers of the base installation
/// ```
public struct LibraryPaths: Sendable, Equatable {
    public let root: URL
    public let previewCache: URL

    public static var applicationSupport: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Driftglass", isDirectory: true)
    }

    public static var defaultRoot: URL { applicationSupport.appendingPathComponent("library", isDirectory: true) }

    /// The preview cache of the default root is `…/Driftglass/cache/previews` (see the run-time
    /// layout in `docs/02-architecture.md`); for any other root it stays inside that root.
    public init(root: URL, previewCache: URL? = nil) {
        let standardized = root.standardizedFileURL
        self.root = standardized
        if let previewCache {
            self.previewCache = previewCache.standardizedFileURL
        } else if standardized.path == LibraryPaths.defaultRoot.standardizedFileURL.path {
            self.previewCache = LibraryPaths.applicationSupport.appendingPathComponent("cache/previews", isDirectory: true)
        } else {
            self.previewCache = standardized.appendingPathComponent("cache/previews", isDirectory: true)
        }
    }

    public var database: URL { root.appendingPathComponent("library.sqlite") }
    public var items: URL { root.appendingPathComponent("items", isDirectory: true) }
    public var base: URL { root.appendingPathComponent("base", isDirectory: true) }
    public var baseAssets: URL { base.appendingPathComponent("assets", isDirectory: true) }
    public var baseProjects: URL { base.appendingPathComponent("projects", isDirectory: true) }
    var lockFile: URL { root.appendingPathComponent(".import.lock") }
    /// Held while a process creates, opens and migrates the database.
    var openLockFile: URL { root.appendingPathComponent(".open.lock") }

    public func itemFolder(key: String) -> URL { items.appendingPathComponent(key, isDirectory: true) }
}

public enum ItemOrigin: String, Sendable, Codable, CaseIterable {
    case workshop, stock, local
}

/// The part of a WEKit scan that the library keeps for an item.
public struct ScanSummary: Codable, Sendable, Equatable {
    public struct Scene: Codable, Sendable, Equatable {
        public var sceneFile: String?
        public var sceneVersion: Int?
        public var objectCount = 0
        public var objectKinds: [String: Int] = [:]
        public var shaderCount = 0
        public var uninspectedShaderCount = 0
        public var effectCount = 0
        public var textureCount = 0
        public var textureFormats: [String: Int] = [:]
        public var textureFailureCount = 0
        public var videoTextureCount = 0
        public var scriptCount = 0
        public var userBindingCount = 0
        public var hasParticles = false
        public var hasPuppets = false
        public var hasTextLayers = false
        public var has3DModels = false
        public var hasSound = false
        public var hasAudioResponse = false
        public var unresolvedReferenceCount = 0
        /// The first twenty.
        public var unresolvedReferences: [String] = []
        public var packageBytes: Int64 = 0
        /// Whether the shared assets folder of the base installation was available for the scan.
        public var scannedWithAssets = false
    }

    public var kind: String
    /// What a player has to open, in words: "scene package scene.pkg", "video clip.mp4", "missing: …".
    public var payload: String
    public var payloadPresent: Bool
    public var propertyCount: Int
    public var supportsAudioProcessing: Bool
    public var scene: Scene?
    public var issueCount: Int
    /// The first twenty.
    public var issues: [String]
    /// Set when the scan itself failed.
    public var scanError: String?
}

public struct LibraryItem: Codable, Sendable, Equatable {
    public var key: String
    public var origin: ItemOrigin
    public var workshopID: String?
    /// `scene`, `video`, `web`, `application`, `preset` or `unknown` (WEKit's `Project.Kind`).
    public var kind: String
    public var title: String
    public var description: String
    public var tags: [String]
    public var contentRating: String?
    public var payloadFile: String?
    /// Relative to the item folder.
    public var previewPath: String?
    public var dependency: String?
    /// The item folder relative to the library root; nil for an item that was never imported.
    public var relativePath: String?
    public var filesPresent: Bool
    public var sizeBytes: Int64
    public var fileCount: Int
    public var fingerprint: String?
    public var sourcePath: String?
    public var sourceDigest: String?
    public var scanSummary: ScanSummary?
    public var issues: [String]
    /// Seconds since 1970.
    public var addedAt: Int64
    public var importedAt: Int64?
    public var updatedAt: Int64
    public var isFavourite: Bool
    /// The manifest of the files our copy was made from, as the Steam client's Workshop manifest
    /// named it when they were imported (schema 7). Nil: not known.
    public var installedManifest: String? = nil
}

/// The filters of a search. Empty arrays and nil mean "any".
public struct ItemQuery: Sendable, Equatable {
    public enum Presence: String, Sendable { case present, missing }
    public enum Sort: String, Sendable, CaseIterable {
        case relevance, title, added, size
        /// Most recently updated first: the Workshop's `time_updated` where it is known, the
        /// library's own record time otherwise (increment 6).
        case updated
        /// Most recently applied first (by the history); items that were never applied follow by title.
        case recent
    }

    public var text: String?
    public var kinds: [String] = []
    /// Every tag must be on the item.
    public var tags: [String] = []
    public var favourite: Bool?
    public var collection: String?
    public var ratings: [String] = []
    public var presence: Presence?
    public var origin: ItemOrigin?
    public var sort: Sort = .relevance
    public var limit: Int?
    public var offset = 0

    public init() {}
}

public struct LibraryCollection: Codable, Sendable, Equatable {
    public var id: Int64
    public var name: String
    public var workshopCollectionID: String?
    public var createdAt: Int64
    public var itemCount: Int
}

public struct HistoryEntry: Codable, Sendable, Equatable {
    public var id: Int64
    public var itemKey: String
    public var appliedAt: Int64
    public var display: String?
    public var title: String?
}

/// A value of a user property: Wallpaper Engine uses booleans, numbers and text (a colour is
/// text such as "0.2 0.4 1").
public enum PropertyValue: Codable, Sendable, Equatable {
    case bool(Bool)
    case number(Double)
    case string(String)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        }
    }

    /// Reads `true`, `false`, a number, or JSON text in quotes; anything else is text as it stands.
    public static func parse(_ text: String) -> PropertyValue {
        if text == "true" { return .bool(true) }
        if text == "false" { return .bool(false) }
        if let number = Double(text), number.isFinite { return .number(number) }
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2,
           let data = text.data(using: .utf8), let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return .string(decoded)
        }
        return .string(text)
    }

    public var text: String {
        switch self {
        case .bool(let value): return value ? "true" : "false"
        case .number(let value):
            return value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        case .string(let value): return value
        }
    }
}

/// The playback options of one wallpaper that the owner changed (increment 4 contract of the agent:
/// `set` and `set-options`, extended by increment 6 with Wallpaper Engine's own options and by
/// round 2 of 1.0.0 with `audio`, `position`, `panX`, `panY`, `zoom` and the scaling `free`). nil
/// means "the default" (of the agent, or of «Применить ко всем»: `DefaultOptions`); the loudness
/// is `volume` of `ItemSettings`, the sound switch its `muted`. Rows written before a name
/// existed do not have it and read as defaults.
public struct PlaybackOptions: Codable, Sendable, Equatable {
    /// 0.1 to 4 (0.25 to 4 before increment 6).
    public var rate: Double?
    /// `fill`, `fit`, `stretch`, `center` or `free` (Wallpaper Engine's «Выравнивание»).
    public var scaling: String?
    /// The colour of the bars for `fit` and `center`: "r g b", components 0 to 1.
    public var background: String?
    /// Mirror left to right.
    public var flip: Bool?
    /// Frame-rate limit, 10 to 120.
    public var fps: Int?
    /// «Показать настройки цвета»: the four sliders below are in force.
    public var color: Bool?
    /// 0 to 100; 50 changes nothing.
    public var brightness: Double?
    public var contrast: Double?
    public var saturation: Double?
    public var hue: Double?
    /// The stem of a colour table in `assets/materials/lut`, or "" for none.
    public var filter: String?
    /// 0 to 100.
    public var filterStrength: Double?
    /// Mouse parallax of a scene whose camera follows the pointer.
    public var parallax: Bool?
    /// «Запись звука»: whether this wallpaper is given the sound of the system (Wallpaper
    /// Engine's `audioprocessing`); the default is true.
    public var audio: Bool?
    /// «Позиция»: where the picture sits along the axis that does not fit, 0 to 100, 50 the
    /// middle (Wallpaper Engine's `alignmentposition`).
    public var position: Double?
    /// «Горизонтально» and «Вертикально» of the free scaling, 0 to 100, 50 the middle
    /// (`alignmentx`, `alignmenty`).
    public var panX: Double?
    public var panY: Double?
    /// «Увеличить» of the free scaling in percent, 100 the natural size (`alignmentz`).
    public var zoom: Double?

    public static let scalings = ["fill", "fit", "stretch", "center", "free"]
    public static let rateRange = 0.1...4.0
    public static let fpsRange = 10...120
    /// The range of the four colour sliders, of the filter strength, of the position and of the
    /// two pan values.
    public static let percentRange = 0.0...100.0
    /// The range of `zoom`, in percent. Wide on purpose: the library keeps what the agent takes;
    /// the agent holds a value to what it can draw.
    public static let zoomRange = 1.0...1000.0

    public init(rate: Double? = nil, scaling: String? = nil, background: String? = nil, flip: Bool? = nil, fps: Int? = nil,
                color: Bool? = nil, brightness: Double? = nil, contrast: Double? = nil, saturation: Double? = nil, hue: Double? = nil,
                filter: String? = nil, filterStrength: Double? = nil, parallax: Bool? = nil, audio: Bool? = nil, position: Double? = nil,
                panX: Double? = nil, panY: Double? = nil, zoom: Double? = nil) {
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
        self.audio = audio
        self.position = position
        self.panX = panX
        self.panY = panY
        self.zoom = zoom
    }

    public var isEmpty: Bool {
        rate == nil && scaling == nil && background == nil && flip == nil && fps == nil && color == nil && brightness == nil && contrast == nil
            && saturation == nil && hue == nil && filter == nil && filterStrength == nil && parallax == nil && audio == nil && position == nil
            && panX == nil && panY == nil && zoom == nil
    }

    /// Three numbers from 0 to 1 out of "r g b"; nil for anything else.
    public static func colourComponents(_ text: String) -> [Double]? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true)
        let numbers = parts.compactMap { Double($0) }
        guard parts.count == 3, numbers.count == 3, numbers.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        return numbers
    }

    /// A colour table is named as the agent takes it: "" (none) or 1 to 64 of `[A-Za-z0-9._-]`,
    /// never a path.
    public static func isFilterName(_ text: String) -> Bool {
        if text.isEmpty { return true }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return text.utf8.count <= 64 && text.unicodeScalars.allSatisfy(allowed.contains) && text != "." && text != ".."
    }

    /// Throws `invalid` for a value outside what the agent takes.
    public func validate() throws {
        if let rate, !(rate.isFinite && PlaybackOptions.rateRange.contains(rate)) {
            throw LibraryError.invalid("the rate must be between 0.1 and 4")
        }
        if let scaling, !PlaybackOptions.scalings.contains(scaling) {
            throw LibraryError.invalid("the scaling must be one of \(PlaybackOptions.scalings.joined(separator: ", "))")
        }
        if let background, PlaybackOptions.colourComponents(background) == nil {
            throw LibraryError.invalid("the background must be three numbers from 0 to 1 (\"r g b\")")
        }
        if let fps, !PlaybackOptions.fpsRange.contains(fps) {
            throw LibraryError.invalid("the frame-rate limit must be between 10 and 120")
        }
        for (name, value) in [("brightness", brightness), ("contrast", contrast), ("saturation", saturation), ("hue", hue), ("filterStrength", filterStrength),
                              ("position", position), ("panX", panX), ("panY", panY)] {
            if let value, !(value.isFinite && PlaybackOptions.percentRange.contains(value)) {
                throw LibraryError.invalid("\(name) must be between 0 and 100")
            }
        }
        if let zoom, !(zoom.isFinite && PlaybackOptions.zoomRange.contains(zoom)) {
            throw LibraryError.invalid("zoom must be between 1 and 1000 percent")
        }
        if let filter, !PlaybackOptions.isFilterName(filter) {
            throw LibraryError.invalid("the filter must be empty or 1 to 64 letters, digits, '.', '-' or '_'")
        }
    }

    /// The options «Применить ко всем обоям» of increment 6 copies as one block: rate, the
    /// colour switch with its four sliders, the filter with its strength, parallax, scaling and
    /// flip. Not the loudness, the colour of the bars, the frame-rate limit or the options of
    /// round 2. (Round 2's «Применить ко всем» chooses option by option: `SharedOption`.)
    public var sharedPart: PlaybackOptions {
        PlaybackOptions(rate: rate, scaling: scaling, flip: flip, color: color, brightness: brightness, contrast: contrast, saturation: saturation,
                        hue: hue, filter: filter, filterStrength: filterStrength, parallax: parallax)
    }

    /// These options with the shared part replaced by `shared`'s; every other option stays.
    public func replacingSharedPart(with shared: PlaybackOptions) -> PlaybackOptions {
        var result = self
        result.rate = shared.rate
        result.scaling = shared.scaling
        result.flip = shared.flip
        result.color = shared.color
        result.brightness = shared.brightness
        result.contrast = shared.contrast
        result.saturation = shared.saturation
        result.hue = shared.hue
        result.filter = shared.filter
        result.filterStrength = shared.filterStrength
        result.parallax = shared.parallax
        return result
    }
}

public struct ItemSettings: Codable, Sendable, Equatable {
    public var itemKey: String
    /// The owner's values for the item's user properties, by property name.
    public var properties: [String: PropertyValue]
    /// The loudness while not muted, 0 to 1; nil means the player's default (1).
    public var volume: Double?
    /// Whether a web wallpaper may reach the outside network. Off unless the owner turns it on.
    public var networkAllowed: Bool
    public var updatedAt: Int64?
    /// The sound switch: true for silent, false for sound; nil until the owner chose.
    public var muted: Bool?
    /// Rate, scaling, background, flip and frame-rate limit, where the owner changed them.
    public var options: PlaybackOptions
    /// The scene engine the owner asked for; nil lets the agent choose (`auto`).
    public var engine: String?

    public init(itemKey: String, properties: [String: PropertyValue] = [:], volume: Double? = nil, networkAllowed: Bool = false, updatedAt: Int64? = nil,
                muted: Bool? = nil, options: PlaybackOptions = PlaybackOptions(), engine: String? = nil) {
        self.itemKey = itemKey
        self.properties = properties
        self.volume = volume
        self.networkAllowed = networkAllowed
        self.updatedAt = updatedAt
        self.muted = muted
        self.options = options
        self.engine = engine
    }
}

/// How a playlist plays, in the terms of the agent's `set-playlist` request (capability
/// `playlist-modes` since round 2 of 1.0.0).
public struct PlaylistSettings: Codable, Sendable, Equatable {
    public enum Order: String, Codable, Sendable, CaseIterable { case sequence, shuffle }

    /// When the wallpaper changes. `timer`, `manual`, `logon`, `daytime` and `weekday` are
    /// Wallpaper Engine's «По таймеру», «Никогда», «При входе в систему», «Время суток» and
    /// «День недели»; `daily` (a change at each of `times`, in order) is Driftglass's own mode
    /// of before 1.0.0 and stays for the playlists that use it.
    public enum Mode: String, Codable, Sendable, CaseIterable {
        case timer, daily, manual, logon, daytime, weekday

        /// The word of Wallpaper Engine's `settings.mode`; nil for `daily`, which it does not have.
        public var windowsName: String? {
            switch self {
            case .timer: return "timer"
            case .manual: return "never"
            case .logon: return "logon"
            case .daytime: return "daytime"
            case .weekday: return "dayofweek"
            case .daily: return nil
            }
        }

        public init?(windowsName: String) {
            switch windowsName.lowercased() {
            case "timer": self = .timer
            case "never": self = .manual
            case "logon": self = .logon
            case "daytime": self = .daytime
            case "dayofweek": self = .weekday
            default: return nil
            }
        }
    }

    public enum Transition: String, Codable, Sendable, CaseIterable { case none, fade }

    public var order: Order
    public var mode: Mode
    /// Seconds between two changes in the mode `timer`, 10 to 86400.
    public var intervalSeconds: Int
    /// The local times of a change in the mode `daily`, as "HH:MM", in the order of the clock.
    public var times: [String]
    public var transition: Transition
    /// The length of a fade, 0.2 to 5 seconds.
    public var transitionSeconds: Double
    /// «Всегда начинать с первых обоев» (Wallpaper Engine's `beginfirst`).
    public var beginFirst: Bool
    /// «Первые обои в списке воспроизводятся только при запуске» (`playintro`); Wallpaper Engine
    /// offers it only together with `beginFirst`.
    public var intro: Bool
    /// «Смена обоев по окончании видео» (`videosequence`).
    public var changeOnVideoEnd: Bool
    /// «Разрешить смену обоев во время паузы» (`updateonpause`).
    public var changeWhilePaused: Bool

    public static let intervalRange = 10...86_400
    public static let transitionRange = 0.2...5.0
    public static let maximumTimes = 96
    /// The most entries of a playlist in the mode `weekday` (one per day of the week).
    public static let weekdayLimit = 7

    public init(order: Order = .sequence, mode: Mode = .timer, intervalSeconds: Int = 1800, times: [String] = [],
                transition: Transition = .fade, transitionSeconds: Double = 1, beginFirst: Bool = false, intro: Bool = false,
                changeOnVideoEnd: Bool = false, changeWhilePaused: Bool = false) {
        self.order = order
        self.mode = mode
        self.intervalSeconds = intervalSeconds
        self.times = times
        self.transition = transition
        self.transitionSeconds = transitionSeconds
        self.beginFirst = beginFirst
        self.intro = intro
        self.changeOnVideoEnd = changeOnVideoEnd
        self.changeWhilePaused = changeWhilePaused
    }

    /// What a new playlist of Wallpaper Engine starts with: a timer of 60 minutes, random order,
    /// a fade of 1500 ms, the four switches off. A display's playlist is made with these.
    public static let windowsDefaults = PlaylistSettings(order: .shuffle, mode: .timer, intervalSeconds: 3600, transition: .fade, transitionSeconds: 1.5)

    enum CodingKeys: String, CodingKey {
        case order, mode, intervalSeconds, times, transition, transitionSeconds, beginFirst, intro, changeOnVideoEnd, changeWhilePaused
    }

    /// Reads also a document written before round 2, which has none of the four switches.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        order = try container.decode(Order.self, forKey: .order)
        mode = try container.decode(Mode.self, forKey: .mode)
        intervalSeconds = try container.decode(Int.self, forKey: .intervalSeconds)
        times = try container.decodeIfPresent([String].self, forKey: .times) ?? []
        transition = try container.decode(Transition.self, forKey: .transition)
        transitionSeconds = try container.decode(Double.self, forKey: .transitionSeconds)
        beginFirst = try container.decodeIfPresent(Bool.self, forKey: .beginFirst) ?? false
        intro = try container.decodeIfPresent(Bool.self, forKey: .intro) ?? false
        changeOnVideoEnd = try container.decodeIfPresent(Bool.self, forKey: .changeOnVideoEnd) ?? false
        changeWhilePaused = try container.decodeIfPresent(Bool.self, forKey: .changeWhilePaused) ?? false
    }

    /// "7:05" and "07:05" as "07:05"; nil for anything that is not a time of the day.
    public static func normalizedTime(_ text: String) -> String? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// The settings as they are stored: times written as "HH:MM", in order, each once. Throws
    /// `invalid` for a value the agent would refuse.
    public func validated() throws -> PlaylistSettings {
        var result = self
        guard PlaylistSettings.intervalRange.contains(intervalSeconds) else {
            throw LibraryError.invalid("the interval must be between 10 and 86400 seconds")
        }
        guard transitionSeconds.isFinite, PlaylistSettings.transitionRange.contains(transitionSeconds) else {
            throw LibraryError.invalid("the length of the transition must be between 0.2 and 5 seconds")
        }
        var seen = Set<String>()
        var clean: [String] = []
        for time in times {
            guard let normal = PlaylistSettings.normalizedTime(time) else {
                throw LibraryError.invalid("\(time) is not a time of the day (HH:MM)")
            }
            if seen.insert(normal).inserted { clean.append(normal) }
        }
        guard clean.count <= PlaylistSettings.maximumTimes else {
            throw LibraryError.invalid("a playlist takes at most \(PlaylistSettings.maximumTimes) times of the day")
        }
        if mode == .daily, clean.isEmpty {
            throw LibraryError.invalid("a playlist that changes at times of the day needs at least one time (HH:MM)")
        }
        result.times = clean.sorted()
        return result
    }

    /// How the seven days of a week are shared among `count` entries of a playlist in the mode
    /// `weekday`, as Wallpaper Engine does it: in order, entry r gets the whole part of (days
    /// left) / (entries left) and the last one the rest. Days are counted from 0, the first day
    /// of the week as the agent counts it. One entry has the whole week; two have days 0…2 and
    /// 3…6; three have 0…1, 2…3 and 4…6; seven have a day each. Empty for a count outside 1…7.
    public static func weekdaySpans(count: Int) -> [ClosedRange<Int>] {
        guard (1...weekdayLimit).contains(count) else { return [] }
        var spans: [ClosedRange<Int>] = []
        var first = 0
        for index in 0..<count {
            let days = index == count - 1 ? weekdayLimit - first : (weekdayLimit - first) / (count - index)
            spans.append(first...(first + days - 1))
            first += days
        }
        return spans
    }
}

/// The day of a playlist in the mode `daytime`, as Wallpaper Engine keeps it: every entry may
/// carry the fraction of the day at which it ends (`daytimeend`, more than 0 and less than 1).
/// The first entry begins at midnight; an entry begins where the one before it ends; the last
/// one ends at midnight and never carries a marker; markers must grow from entry to entry, and one
/// that does not is dropped; entries without a marker share the time up to the next marker (or
/// to midnight) in equal parts with the entry that carries it.
public enum PlaylistDay {
    /// The markers as they count: nil for one that is not more than 0 and less than 1, that is
    /// not larger than the marker before it, or that sits on the last entry.
    public static func normalized(_ dayEnds: [Double?]) -> [Double?] {
        var result: [Double?] = []
        var last = 0.0
        for (index, marker) in dayEnds.enumerated() {
            if let marker, marker.isFinite, marker > last, marker < 1, index < dayEnds.count - 1 {
                result.append(marker)
                last = marker
            } else {
                result.append(nil)
            }
        }
        return result
    }

    /// The fraction of the day at which each entry ends (the last one 1).
    public static func ends(_ dayEnds: [Double?]) -> [Double] {
        let markers = normalized(dayEnds)
        var result = [Double](repeating: 1, count: markers.count)
        var runStart = 0
        var from = 0.0
        for index in markers.indices {
            let fixed: Double? = index == markers.count - 1 ? 1 : markers[index]
            guard let fixed else { continue }
            let length = Double(index - runStart + 1)
            for member in runStart...index {
                result[member] = member == index ? fixed : from + (fixed - from) * Double(member - runStart + 1) / length
            }
            runStart = index + 1
            from = fixed
        }
        return result
    }

    /// The minutes of the day each entry holds: from `start` up to, not including, `end`
    /// (0 to 1440, rounded to whole minutes).
    public static func minutes(_ dayEnds: [Double?]) -> [(start: Int, end: Int)] {
        var result: [(start: Int, end: Int)] = []
        var start = 0
        for end in ends(dayEnds) {
            let minute = min(1440, max(start, Int((end * 1440).rounded())))
            result.append((start, minute))
            start = minute
        }
        return result
    }

    /// The entry that holds a minute of the day (0 to 1439); nil for an empty playlist.
    public static func index(atMinute minute: Int, dayEnds: [Double?]) -> Int? {
        let spans = minutes(dayEnds)
        guard !spans.isEmpty else { return nil }
        let clock = min(1439, max(0, minute))
        return spans.firstIndex { clock >= $0.start && clock < $0.end } ?? spans.count - 1
    }
}

/// Whose a playlist is: one of the saved ones («Сохраненные списки воспроизведения») or the
/// playlist of a display (the strip in the bottom bar of the window).
public enum PlaylistKind: String, Codable, Sendable, CaseIterable {
    case saved, display
}

/// Names one playlist: a saved one by its name (case ignored in any script), or a display's own
/// by the display's UUID as the agent reports it (or `id:<number>` for a display without one).
public enum PlaylistRef: Hashable, Sendable, CustomStringConvertible {
    case saved(String)
    case display(String)

    public var description: String {
        switch self {
        case .saved(let name): return "the playlist \(name)"
        case .display(let uuid): return "the playlist of the display \(uuid)"
        }
    }
}

/// An ordered list of wallpapers that the agent plays by itself.
public struct Playlist: Codable, Sendable, Equatable {
    public var id: Int64
    /// The name of a saved playlist. For a display's playlist: the name of the saved playlist
    /// it was loaded from or saved as, "" when it never was.
    public var name: String
    public var settings: PlaylistSettings
    public var createdAt: Int64
    public var updatedAt: Int64
    /// The number of entries (a wallpaper that is there twice counts twice).
    public var itemCount: Int
    /// How many of its entries have their files in the library.
    public var presentCount: Int
    public var kind: PlaylistKind = .saved
    /// The display a playlist of the kind `display` belongs to; nil for a saved one.
    public var displayUUID: String? = nil

    /// The most entries a playlist takes through the store (what the agent plays).
    public static let maximumEntries = 1000

    public var ref: PlaylistRef {
        if kind == .display, let displayUUID { return .display(displayUUID) }
        return .saved(name)
    }
}

/// One entry of a playlist: a wallpaper at a place, with what Wallpaper Engine keeps per entry.
/// The same wallpaper may have several entries.
public struct PlaylistEntry: Codable, Sendable, Equatable, Identifiable {
    /// Stable for the life of the entry and never used again in this library.
    public var entryID: Int64
    public var itemKey: String
    /// The place in the playlist, counted from 1.
    public var position: Int
    /// The local preset («Ваши пресеты») this entry plays with; nil: the saved settings.
    public var presetName: String?
    /// In the mode `daytime`: the fraction of the day at which the entry ends, as it counts
    /// (`PlaylistDay.normalized`); nil: no marker, or another mode.
    public var dayEnd: Double?
    public var addedAt: Int64
    /// From the wallpaper's row; nil and false when the library has no row for the key any more.
    public var title: String?
    public var kind: String?
    public var filesPresent: Bool
    /// The item folder relative to the library root.
    public var relativePath: String?
    /// Relative to the item folder.
    public var previewPath: String?

    public var id: Int64 { entryID }
}

/// The playlist of one display with its entries in order: what the strip in the bottom bar shows.
public struct PlaylistStrip: Codable, Sendable, Equatable {
    /// The display's key as the library keeps it (a UUID in capitals).
    public var display: String
    /// nil when the display has no playlist yet (the strip is empty).
    public var playlist: Playlist?
    public var entries: [PlaylistEntry]
    /// Only after «Загрузить» (`loadPlaylist`): how many entries of the saved playlist were not
    /// loaded because a playlist takes `Playlist.maximumEntries` (a saved playlist of before
    /// schema 8 may hold more). 0 everywhere else.
    public var overLimit = 0

    init(display: String, playlist: Playlist?, entries: [PlaylistEntry], overLimit: Int = 0) {
        self.display = display
        self.playlist = playlist
        self.entries = entries
        self.overLimit = overLimit
    }

    enum CodingKeys: String, CodingKey { case display, playlist, entries, overLimit }

    /// Reads also a document written before `overLimit` existed.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        display = try container.decode(String.self, forKey: .display)
        playlist = try container.decodeIfPresent(Playlist.self, forKey: .playlist)
        entries = try container.decode([PlaylistEntry].self, forKey: .entries)
        overLimit = try container.decodeIfPresent(Int.self, forKey: .overLimit) ?? 0
    }
}

/// What `LibraryStore.savePlaylist` did.
public struct PlaylistSaveResult: Codable, Sendable, Equatable {
    public var playlist: Playlist
    /// The entries of the playlist as they are now, in order.
    public var entries: [PlaylistEntry]
    /// The playlist was there before (false: it was made now).
    public var replaced: Bool
    /// Keys that were not added because the playlist was full (1000 entries; 7 in the mode `weekday`).
    public var overLimit: [String]
}

/// What adding wallpapers to a playlist did.
public struct PlaylistAddResult: Codable, Sendable, Equatable {
    /// The new entries, in the order they were added.
    public var added: [PlaylistEntry]
    /// Keys that were not added because the playlist holds them and repeats were not asked for.
    public var alreadyThere: [String]
    /// Keys that were not added because the playlist is full (1000 entries; 7 in the mode `weekday`).
    public var overLimit: [String]
}

/// What the Steam Web API says about one Workshop file. Since increment 6 the author's public
/// Steam id (`creator`, 17 digits) is kept, for «Другие работы автора»; it is the id of the
/// wallpaper's author, never of the owner.
public struct WorkshopFileDetails: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case available
        /// Result 9 and every other result than 1: removed from the Workshop, hidden, or never existed.
        case unavailable
        /// A Workshop collection, not a wallpaper.
        case collection
        /// A file of another application.
        case otherApp
    }

    public var workshopID: String
    public var result: Int
    public var title: String?
    public var description: String?
    public var fileSize: Int64?
    public var previewURL: String?
    public var previewFile: String?
    public var timeCreated: Int64?
    public var timeUpdated: Int64?
    public var visibility: Int?
    public var banned: Bool
    public var tags: [String]
    public var kind: String?
    public var contentRating: String?
    public var creatorAppID: Int?
    public var consumerAppID: Int?
    /// The author's public Steam id (64-bit, 17 digits); nil when unknown.
    public var creator: String?
    public var subscriptions: Int64?
    public var favorited: Int64?
    public var views: Int64?
    public var fetchedAt: Int64
    // Schema 7: what the Workshop's public pages say beyond the keyless API. All optional; a
    // record that does not set one keeps what was stored before.
    /// The manifest of the file's content now (`hcontent_file`).
    public var hcontentFile: String? = nil
    /// 0 to 5; -1: not rated yet.
    public var starRating: Double? = nil
    public var totalVotes: Int64? = nil
    public var numComments: Int64? = nil
    /// How many presets build on this wallpaper.
    public var numChildren: Int64? = nil
    public var authorName: String? = nil
    public var shortDescription: String? = nil

    public init(workshopID: String, result: Int, fetchedAt: Int64) {
        self.workshopID = workshopID
        self.result = result
        self.fetchedAt = fetchedAt
        banned = false
        tags = []
    }

    public var status: Status {
        if result != 1 { return .unavailable }
        if creatorAppID == 766 { return .collection }
        if let consumerAppID, String(consumerAppID) != SteamGate.appID { return .otherApp }
        return .available
    }

    /// The largest size taken from a reply (1 TiB). A size outside 0 to this is not a size of a
    /// wallpaper and is stored as unknown, so that sums over many items cannot overflow.
    public static let maximumPlausibleSize: Int64 = 1 << 40

    public static func plausibleSize(_ size: Int64) -> Int64? {
        size >= 0 && size <= maximumPlausibleSize ? size : nil
    }

    public static let kindTags = ["scene", "video", "web", "application", "preset"]
    public static let ratingTags = ["everyone", "questionable", "mature"]

    /// The kind of wallpaper as the Workshop tags name it ("Scene", "Video", "Web", "Application").
    public static func kind(fromTags tags: [String]) -> String? {
        let lower = tags.map { $0.lowercased() }
        return kindTags.first { lower.contains($0) }
    }

    public static func contentRating(fromTags tags: [String]) -> String? {
        tags.first { ratingTags.contains($0.lowercased()) }
    }

    /// A Steam id of an account as the Web API writes it: 17 digits starting with 7656.
    public static func steamID(_ text: String?) -> String? {
        guard let text, text.utf8.count == 17, text.hasPrefix("7656"), text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return text
    }
}

public struct WantedList: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case subscriptions, favourites, own, collection, custom
    }

    public var id: Int64
    public var name: String
    public var kind: Kind
    /// Where the list came from, in words ("3 saved pages", "collection 123 through the Web API").
    public var source: String?
    /// How many entries the source said it has, when it said so.
    public var declaredTotal: Int?
    public var createdAt: Int64
    public var updatedAt: Int64
    public var itemCount: Int
    public var presentCount: Int
}

public struct WantedEntry: Codable, Sendable, Equatable {
    public var workshopID: String
    public var title: String?

    public init(workshopID: String, title: String? = nil) {
        self.workshopID = workshopID
        self.title = title
    }
}

public struct WantedItem: Codable, Sendable, Equatable {
    public var workshopID: String
    public var position: Int
    public var title: String?
    public var present: Bool
}

public struct LibraryStatus: Codable, Sendable, Equatable {
    public struct KindCount: Codable, Sendable, Equatable {
        public var kind: String
        public var present: Int
        public var missing: Int
        public var bytes: Int64
    }

    public var root: String
    public var schemaVersion: Int
    public var sqliteVersion: String
    public var itemCount: Int
    public var presentCount: Int
    public var missingCount: Int
    public var itemBytes: Int64
    public var kinds: [KindCount]
    public var basePresent: Bool
    public var baseBytes: Int64
    public var baseFileCount: Int
    public var baseImportedAt: Int64?
    /// Set when the base installation was taken from a Steam download without a sign that the
    /// download had ended (only the quiet period spoke for it); says why.
    public var baseProvisional: String?
    public var stockCount: Int
    public var favouriteCount: Int
    public var collectionCount: Int
    public var playlistCount: Int
    public var historyCount: Int
    public var wantedLists: [WantedList]
    public var metadataCount: Int
    public var metadataUnavailableCount: Int
    public var freeBytes: Int64?
    public var minimumFreeBytes: Int64
}
