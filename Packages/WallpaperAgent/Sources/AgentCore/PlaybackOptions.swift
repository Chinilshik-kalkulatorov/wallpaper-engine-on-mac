import CoreGraphics
import Foundation

/// How the picture of a wallpaper meets a display of another shape (the option `scaling`).
public enum ScalingMode: String, Codable, CaseIterable, Sendable {
    /// Cover the display and crop what does not fit.
    case fill
    /// Show all of the picture, with bars of the background colour.
    case fit
    /// Fill the display exactly and change the shape of the picture.
    case stretch
    /// One pixel of the picture on one pixel of the display, centred.
    case center
    /// Round 2 of 1.0.0 (Wallpaper Engine's «Свободный»): all of the picture at `zoom` percent
    /// of the size `fit` gives it, placed by `panX` and `panY`.
    case free
}

/// The playback options of a wallpaper as they are in force, every name present
/// (docs/02-architecture.md, "Playback options"; `wallpaper.options` in the status).
public struct PlaybackOptions: Codable, Equatable, Sendable {
    /// Loudness while not muted, 0 to 1. `muted` stays the switch.
    public var volume: Double
    /// Playback rate, 0.1 to 4 (Wallpaper Engine's «Скорость воспроизведения» 10 to 200 % is
    /// 0.1 to 2): a video, and a scene's clock where the host can.
    public var rate: Double
    /// `fill`, `fit`, `stretch` or `center`.
    public var scaling: String
    /// Colour of the bars for `fit` and `center`: "r g b", components 0 to 1.
    public var background: String
    /// Mirror left to right.
    public var flip: Bool
    /// Frame-rate limit for scenes and web pages, 10 to 120.
    public var fps: Int

    // Wallpaper Engine's per-wallpaper options (increment 6; docs/02-architecture.md, "Agent and
    // hosts: Wallpaper Engine's per-wallpaper options").

    /// «Показать настройки цвета»: the four sliders below are in force while this is true.
    public var color: Bool
    /// 0 to 100; 50 changes nothing.
    public var brightness: Double
    public var contrast: Double
    public var saturation: Double
    public var hue: Double
    /// «Фильтр изображений»: "" for none, or the stem of a file in `assets/materials/lut`.
    public var filter: String
    /// 0 to 100.
    public var filterStrength: Double
    /// Mouse parallax, for scenes whose camera follows the pointer.
    public var parallax: Bool

    // Round 2 of 1.0.0.

    /// «Запись звука»: this wallpaper gets the sound audio response captures. False: it gets
    /// silence, whatever the rule `audio` says.
    public var audio: Bool
    /// «Позиция», 0 to 100: where the picture sits along the axis on which it does not match
    /// the display, for `fill` (the part that is cropped) and `fit` (the bars). 50 is the middle.
    public var position: Double
    /// «Горизонтально» and «Вертикально» of `free`, 0 to 100: 0 puts the picture's left (top)
    /// edge on the display's, 100 its right (bottom) edge, 50 centres it.
    public var panX: Double
    public var panY: Double
    /// «Увеличить» of `free`, 10 to 1000 percent of the size `fit` gives the picture.
    public var zoom: Double

    public init(volume: Double = 1, rate: Double = 1, scaling: String = ScalingMode.fill.rawValue,
                background: String = PlaybackOptions.defaultBackground, flip: Bool = false, fps: Int,
                color: Bool = false, brightness: Double = PlaybackOptions.neutralSlider, contrast: Double = PlaybackOptions.neutralSlider,
                saturation: Double = PlaybackOptions.neutralSlider, hue: Double = PlaybackOptions.neutralSlider, filter: String = "",
                filterStrength: Double = PlaybackOptions.fullStrength, parallax: Bool = true, audio: Bool = true,
                position: Double = PlaybackOptions.middle, panX: Double = PlaybackOptions.middle, panY: Double = PlaybackOptions.middle,
                zoom: Double = PlaybackOptions.fullZoom) {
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

    enum CodingKeys: String, CodingKey {
        case volume, rate, scaling, background, flip, fps, color, brightness, contrast, saturation, hue, filter, filterStrength, parallax
        case audio, position, panX, panY, zoom
    }

    /// The names of increment 6 and of round 2 of 1.0.0 may be missing in what an older agent
    /// wrote: their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        volume = try container.decode(Double.self, forKey: .volume)
        rate = try container.decode(Double.self, forKey: .rate)
        scaling = try container.decode(String.self, forKey: .scaling)
        background = try container.decode(String.self, forKey: .background)
        flip = try container.decode(Bool.self, forKey: .flip)
        fps = try container.decode(Int.self, forKey: .fps)
        color = try container.decodeIfPresent(Bool.self, forKey: .color) ?? false
        brightness = try container.decodeIfPresent(Double.self, forKey: .brightness) ?? Self.neutralSlider
        contrast = try container.decodeIfPresent(Double.self, forKey: .contrast) ?? Self.neutralSlider
        saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? Self.neutralSlider
        hue = try container.decodeIfPresent(Double.self, forKey: .hue) ?? Self.neutralSlider
        filter = try container.decodeIfPresent(String.self, forKey: .filter) ?? ""
        filterStrength = try container.decodeIfPresent(Double.self, forKey: .filterStrength) ?? Self.fullStrength
        parallax = try container.decodeIfPresent(Bool.self, forKey: .parallax) ?? true
        audio = try container.decodeIfPresent(Bool.self, forKey: .audio) ?? true
        position = try container.decodeIfPresent(Double.self, forKey: .position) ?? Self.middle
        panX = try container.decodeIfPresent(Double.self, forKey: .panX) ?? Self.middle
        panY = try container.decodeIfPresent(Double.self, forKey: .panY) ?? Self.middle
        zoom = try container.decodeIfPresent(Double.self, forKey: .zoom) ?? Self.fullZoom
    }

    /// `position`, `panX` and `panY`: the middle.
    public static let middle = 50.0
    public static let fullZoom = 100.0
    public static let zoomRange = 10.0...1000.0
    public static let defaultBackground = "0 0 0"
    public static let volumeRange = 0.0...1.0
    public static let rateRange = 0.1...4.0
    public static let fpsRange = 10...120
    /// The four colour sliders, and the strength of the filter.
    public static let sliderRange = 0.0...100.0
    public static let neutralSlider = 50.0
    public static let fullStrength = 100.0
    /// The names a request may give, in the order of the contract's table.
    public static let names = ["volume", "rate", "scaling", "background", "flip", "fps",
                               "color", "brightness", "contrast", "saturation", "hue", "filter", "filterStrength", "parallax",
                               "audio", "position", "panX", "panY", "zoom"]
    /// The names of round 2 of 1.0.0 that place the picture.
    public static let placementNames = ["position", "panX", "panY", "zoom"]

    /// Where the picture sits, for `ScalingGeometry.contentRect`.
    public var placement: ScalingGeometry.Placement {
        ScalingGeometry.Placement(position: position, panX: panX, panY: panY, zoom: zoom)
    }
    /// The names of Wallpaper Engine's per-wallpaper options (increment 6), in that order.
    public static let engineNames = ["color", "brightness", "contrast", "saturation", "hue", "filter", "filterStrength", "parallax"]

    /// True when the colour settings change the picture: `color` is on and a slider is off 50.
    public var colourAdjusted: Bool {
        color && (brightness != Self.neutralSlider || contrast != Self.neutralSlider || saturation != Self.neutralSlider
                  || hue != Self.neutralSlider)
    }

    /// True when a filter is chosen and has any strength.
    public var filterActive: Bool { !filter.isEmpty && filterStrength > 0 }

    /// The names whose value differs between two sets of options, in the order of `names`.
    public static func differences(_ old: PlaybackOptions, _ new: PlaybackOptions) -> [String] {
        var names: [String] = []
        if old.volume != new.volume { names.append("volume") }
        if old.rate != new.rate { names.append("rate") }
        if old.scaling != new.scaling { names.append("scaling") }
        if old.background != new.background { names.append("background") }
        if old.flip != new.flip { names.append("flip") }
        if old.fps != new.fps { names.append("fps") }
        if old.color != new.color { names.append("color") }
        if old.brightness != new.brightness { names.append("brightness") }
        if old.contrast != new.contrast { names.append("contrast") }
        if old.saturation != new.saturation { names.append("saturation") }
        if old.hue != new.hue { names.append("hue") }
        if old.filter != new.filter { names.append("filter") }
        if old.filterStrength != new.filterStrength { names.append("filterStrength") }
        if old.parallax != new.parallax { names.append("parallax") }
        if old.audio != new.audio { names.append("audio") }
        if old.position != new.position { names.append("position") }
        if old.panX != new.panX { names.append("panX") }
        if old.panY != new.panY { names.append("panY") }
        if old.zoom != new.zoom { names.append("zoom") }
        return names
    }

    /// A filter name as the contract allows it: "" (none), or 1 to 64 of `[A-Za-z0-9._-]` and
    /// neither "." nor "..": the stem of a file in `assets/materials/lut`, never a path.
    public static func isValidFilterName(_ name: String) -> Bool {
        if name.isEmpty { return true }
        guard name.utf8.count <= 64, name != ".", name != ".." else { return false }
        return name.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2E || byte == 0x5F || byte == 0x2D
        }
    }

    public var scalingMode: ScalingMode { ScalingMode(rawValue: scaling) ?? .fill }

    /// The three components of `background`, each 0 to 1 (black for a text that is not a colour,
    /// which a value that went through `OptionChanges.parse` never is).
    public var backgroundComponents: (red: Double, green: Double, blue: Double) {
        OptionChanges.colour(background) ?? (0, 0, 0)
    }

    public var backgroundColour: CGColor {
        let parts = backgroundComponents
        return CGColor(srgbRed: parts.red, green: parts.green, blue: parts.blue, alpha: 1)
    }
}

/// The options a request names: only what is given. Also what is saved with a wallpaper, so that
/// a name the owner never set keeps following its default (the frame rate follows the rule).
public struct OptionChanges: Codable, Equatable, Sendable {
    public var volume: Double?
    public var rate: Double?
    public var scaling: ScalingMode?
    public var background: String?
    public var flip: Bool?
    public var fps: Int?
    public var color: Bool?
    public var brightness: Double?
    public var contrast: Double?
    public var saturation: Double?
    public var hue: Double?
    public var filter: String?
    public var filterStrength: Double?
    public var parallax: Bool?
    public var audio: Bool?
    public var position: Double?
    public var panX: Double?
    public var panY: Double?
    public var zoom: Double?
    /// Names a `set-options` gave as JSON null: back to their default (for `fps`, back to
    /// following the rule). Never saved: what is saved has no value for such a name.
    public var resets: Set<String> = []

    enum CodingKeys: String, CodingKey {
        case volume, rate, scaling, background, flip, fps, color, brightness, contrast, saturation, hue, filter, filterStrength, parallax
        case audio, position, panX, panY, zoom
    }

    public init(volume: Double? = nil, rate: Double? = nil, scaling: ScalingMode? = nil, background: String? = nil,
                flip: Bool? = nil, fps: Int? = nil, color: Bool? = nil, brightness: Double? = nil, contrast: Double? = nil,
                saturation: Double? = nil, hue: Double? = nil, filter: String? = nil, filterStrength: Double? = nil,
                parallax: Bool? = nil, audio: Bool? = nil, position: Double? = nil, panX: Double? = nil, panY: Double? = nil,
                zoom: Double? = nil, resets: Set<String> = []) {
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
        self.resets = resets
    }

    public var isEmpty: Bool { self == OptionChanges() }

    /// The same values without the resets (what a name given as null in a `set` or a playlist
    /// item means anyway: the default).
    public var withoutResets: OptionChanges {
        var copy = self
        copy.resets = []
        return copy
    }

    /// The names that are given, in the order of `PlaybackOptions.names`.
    public var names: [String] {
        var names: [String] = []
        if volume != nil { names.append("volume") }
        if rate != nil { names.append("rate") }
        if scaling != nil { names.append("scaling") }
        if background != nil { names.append("background") }
        if flip != nil { names.append("flip") }
        if fps != nil { names.append("fps") }
        if color != nil { names.append("color") }
        if brightness != nil { names.append("brightness") }
        if contrast != nil { names.append("contrast") }
        if saturation != nil { names.append("saturation") }
        if hue != nil { names.append("hue") }
        if filter != nil { names.append("filter") }
        if filterStrength != nil { names.append("filterStrength") }
        if parallax != nil { names.append("parallax") }
        if audio != nil { names.append("audio") }
        if position != nil { names.append("position") }
        if panX != nil { names.append("panX") }
        if panY != nil { names.append("panY") }
        if zoom != nil { names.append("zoom") }
        return names
    }

    /// These values over `base`; a name in `resets` loses the value `base` had.
    public func merged(over base: OptionChanges) -> OptionChanges {
        var base = base
        if resets.contains("volume") { base.volume = nil }
        if resets.contains("rate") { base.rate = nil }
        if resets.contains("scaling") { base.scaling = nil }
        if resets.contains("background") { base.background = nil }
        if resets.contains("flip") { base.flip = nil }
        if resets.contains("fps") { base.fps = nil }
        if resets.contains("color") { base.color = nil }
        if resets.contains("brightness") { base.brightness = nil }
        if resets.contains("contrast") { base.contrast = nil }
        if resets.contains("saturation") { base.saturation = nil }
        if resets.contains("hue") { base.hue = nil }
        if resets.contains("filter") { base.filter = nil }
        if resets.contains("filterStrength") { base.filterStrength = nil }
        if resets.contains("parallax") { base.parallax = nil }
        if resets.contains("audio") { base.audio = nil }
        if resets.contains("position") { base.position = nil }
        if resets.contains("panX") { base.panX = nil }
        if resets.contains("panY") { base.panY = nil }
        if resets.contains("zoom") { base.zoom = nil }
        return OptionChanges(volume: volume ?? base.volume, rate: rate ?? base.rate, scaling: scaling ?? base.scaling,
                             background: background ?? base.background, flip: flip ?? base.flip, fps: fps ?? base.fps,
                             color: color ?? base.color, brightness: brightness ?? base.brightness, contrast: contrast ?? base.contrast,
                             saturation: saturation ?? base.saturation, hue: hue ?? base.hue, filter: filter ?? base.filter,
                             filterStrength: filterStrength ?? base.filterStrength, parallax: parallax ?? base.parallax,
                             audio: audio ?? base.audio, position: position ?? base.position, panX: panX ?? base.panX,
                             panY: panY ?? base.panY, zoom: zoom ?? base.zoom)
    }

    /// The options in force: what is given here, and the defaults for the rest. `defaultFPS` is
    /// the frame-rate limit of the rules.
    public func resolved(defaultFPS: Int) -> PlaybackOptions {
        PlaybackOptions(volume: volume ?? 1, rate: rate ?? 1, scaling: (scaling ?? .fill).rawValue,
                        background: background ?? PlaybackOptions.defaultBackground, flip: flip ?? false,
                        fps: fps ?? defaultFPS, color: color ?? false, brightness: brightness ?? PlaybackOptions.neutralSlider,
                        contrast: contrast ?? PlaybackOptions.neutralSlider, saturation: saturation ?? PlaybackOptions.neutralSlider,
                        hue: hue ?? PlaybackOptions.neutralSlider, filter: filter ?? "",
                        filterStrength: filterStrength ?? PlaybackOptions.fullStrength, parallax: parallax ?? true,
                        audio: audio ?? true, position: position ?? PlaybackOptions.middle, panX: panX ?? PlaybackOptions.middle,
                        panY: panY ?? PlaybackOptions.middle, zoom: zoom ?? PlaybackOptions.fullZoom)
    }

    /// The three components of a colour text "r g b", each 0 to 1, or nil when it is not one.
    public static func colour(_ text: String) -> (red: Double, green: Double, blue: Double)? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true).map { Double($0) }
        guard parts.count == 3, let red = parts[0], let green = parts[1], let blue = parts[2],
              [red, green, blue].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        return (red, green, blue)
    }

    /// A colour written out again as plain decimals, so that what is saved and shown does not
    /// depend on how the request spelled it ("1.0 0 0e0" becomes "1 0 0").
    static func canonicalColour(_ parts: (red: Double, green: Double, blue: Double)) -> String {
        func text(_ value: Double) -> String {
            let rounded = (value * 10_000).rounded() / 10_000
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        }
        return "\(text(parts.red)) \(text(parts.green)) \(text(parts.blue))"
    }

    /// Reads the `options` object of a request (a value produced by `JSONSerialization`). An
    /// unknown name, or something that is not an object, is `bad-request`; a value of the wrong
    /// type or outside its range is `invalid-property`, and the text names the option and what
    /// it takes.
    public static func parse(_ raw: Any) -> Result<OptionChanges, Failure> {
        guard let object = raw as? [String: Any] else {
            return .failure(Failure(.badRequest, "field \"options\" must be an object of option names and values"))
        }
        let unknown = object.keys.filter { !PlaybackOptions.names.contains($0) }.sorted()
        guard unknown.isEmpty else {
            return .failure(Failure(.badRequest, "unknown option \(unknown.map { "\"\($0)\"" }.joined(separator: ", ")) "
                + "(known: \(PlaybackOptions.names.joined(separator: ", ")))"))
        }
        var changes = OptionChanges()
        // JSON null: the option goes back to its default (docs/02-architecture.md, "Clarifications").
        for (name, value) in object where value is NSNull { changes.resets.insert(name) }
        func number(_ name: String) -> Double? {
            guard let value = object[name] as? NSNumber, !ControlRequest.isBoolean(value), value.doubleValue.isFinite else { return nil }
            return value.doubleValue
        }
        func invalid(_ text: String) -> Result<OptionChanges, Failure> { .failure(Failure(.invalidProperty, text)) }
        func shown(_ name: String) -> String {
            guard let value = object[name] else { return "nothing" }
            if let text = value as? String { return "\"\(text)\"" }
            if let number = value as? NSNumber {
                return ControlRequest.isBoolean(number) ? (number.boolValue ? "true" : "false") : "\(number)"
            }
            return value is NSNull ? "null" : "that value"
        }
        if object["volume"] != nil, !(object["volume"] is NSNull) {
            guard let value = number("volume"), PlaybackOptions.volumeRange.contains(value) else {
                return invalid("option \"volume\" takes a number from 0 to 1, not \(shown("volume"))")
            }
            changes.volume = value
        }
        if object["rate"] != nil, !(object["rate"] is NSNull) {
            guard let value = number("rate"), PlaybackOptions.rateRange.contains(value) else {
                return invalid("option \"rate\" takes a number from 0.1 to 4, not \(shown("rate"))")
            }
            changes.rate = value
        }
        if object["scaling"] != nil, !(object["scaling"] is NSNull) {
            guard let text = object["scaling"] as? String, let mode = ScalingMode(rawValue: text) else {
                return invalid("option \"scaling\" takes fill, fit, stretch, center or free, not \(shown("scaling"))")
            }
            changes.scaling = mode
        }
        if object["background"] != nil, !(object["background"] is NSNull) {
            guard let text = object["background"] as? String, let parts = colour(text) else {
                return invalid("option \"background\" takes a colour \"r g b\" with three numbers from 0 to 1, not \(shown("background"))")
            }
            changes.background = canonicalColour(parts)
        }
        if object["flip"] != nil, !(object["flip"] is NSNull) {
            guard let value = object["flip"] as? NSNumber, ControlRequest.isBoolean(value) else {
                return invalid("option \"flip\" takes true or false, not \(shown("flip"))")
            }
            changes.flip = value.boolValue
        }
        if object["fps"] != nil, !(object["fps"] is NSNull) {
            // (`Int(exactly:)`: a number far out of range must be refused, not converted.)
            guard let value = number("fps"), let whole = Int(exactly: value), PlaybackOptions.fpsRange.contains(whole) else {
                return invalid("option \"fps\" takes a whole number from 10 to 120, not \(shown("fps"))")
            }
            changes.fps = whole
        }
        for name in ["color", "parallax", "audio"] where object[name] != nil && !(object[name] is NSNull) {
            guard let value = object[name] as? NSNumber, ControlRequest.isBoolean(value) else {
                return invalid("option \"\(name)\" takes true or false, not \(shown(name))")
            }
            switch name {
            case "color": changes.color = value.boolValue
            case "parallax": changes.parallax = value.boolValue
            default: changes.audio = value.boolValue
            }
        }
        for name in ["brightness", "contrast", "saturation", "hue", "filterStrength", "position", "panX", "panY"]
            where object[name] != nil && !(object[name] is NSNull) {
            guard let value = number(name), PlaybackOptions.sliderRange.contains(value) else {
                return invalid("option \"\(name)\" takes a number from 0 to 100, not \(shown(name))")
            }
            switch name {
            case "brightness": changes.brightness = value
            case "contrast": changes.contrast = value
            case "saturation": changes.saturation = value
            case "hue": changes.hue = value
            case "position": changes.position = value
            case "panX": changes.panX = value
            case "panY": changes.panY = value
            default: changes.filterStrength = value
            }
        }
        if object["zoom"] != nil, !(object["zoom"] is NSNull) {
            guard let value = number("zoom"), PlaybackOptions.zoomRange.contains(value) else {
                return invalid("option \"zoom\" takes a number from 10 to 1000 (percent), not \(shown("zoom"))")
            }
            changes.zoom = value
        }
        if object["filter"] != nil, !(object["filter"] is NSNull) {
            guard let text = object["filter"] as? String, PlaybackOptions.isValidFilterName(text) else {
                return invalid("option \"filter\" takes \"\" (none) or the name of a colour table of assets/materials/lut: 1 to 64 "
                    + "letters, digits, dots, dashes or underscores, not a path; not \(shown("filter"))")
            }
            changes.filter = text
        }
        return .success(changes)
    }

    /// For `JSONSerialization`: the names that are given, and null for the resets.
    public var jsonObject: [String: Any] {
        var object: [String: Any] = [:]
        for name in resets { object[name] = NSNull() }
        if let volume { object["volume"] = volume }
        if let rate { object["rate"] = rate }
        if let scaling { object["scaling"] = scaling.rawValue }
        if let background { object["background"] = background }
        if let flip { object["flip"] = flip }
        if let fps { object["fps"] = fps }
        if let color { object["color"] = color }
        if let brightness { object["brightness"] = brightness }
        if let contrast { object["contrast"] = contrast }
        if let saturation { object["saturation"] = saturation }
        if let hue { object["hue"] = hue }
        if let filter { object["filter"] = filter }
        if let filterStrength { object["filterStrength"] = filterStrength }
        if let parallax { object["parallax"] = parallax }
        if let audio { object["audio"] = audio }
        if let position { object["position"] = position }
        if let panX { object["panX"] = panX }
        if let panY { object["panY"] = panY }
        if let zoom { object["zoom"] = zoom }
        return object
    }
}

/// What a change of one option does to the wallpaper that is showing.
public enum OptionReach: String, Codable, Sendable {
    /// It changes while the wallpaper goes on.
    case live
    /// The wallpaper is loaded again to show it.
    case reload
    /// This wallpaper and its renderer have nothing the option could change.
    case none
}

/// `wallpaper.optionSupport`: for each option, what a change does for this wallpaper and its
/// renderer, so that a client can disable a control that does nothing and say when a change
/// starts the wallpaper over.
public struct OptionSupport: Codable, Equatable, Sendable {
    public var volume: OptionReach
    public var rate: OptionReach
    public var scaling: OptionReach
    public var background: OptionReach
    public var flip: OptionReach
    public var fps: OptionReach
    // Increment 6.
    public var color: OptionReach
    public var brightness: OptionReach
    public var contrast: OptionReach
    public var saturation: OptionReach
    public var hue: OptionReach
    public var filter: OptionReach
    public var filterStrength: OptionReach
    public var parallax: OptionReach
    // Round 2 of 1.0.0.
    public var audio: OptionReach
    public var position: OptionReach
    public var panX: OptionReach
    public var panY: OptionReach
    public var zoom: OptionReach

    public init(volume: OptionReach = .none, rate: OptionReach = .none, scaling: OptionReach = .none,
                background: OptionReach = .none, flip: OptionReach = .none, fps: OptionReach = .none,
                color: OptionReach = .none, brightness: OptionReach = .none, contrast: OptionReach = .none,
                saturation: OptionReach = .none, hue: OptionReach = .none, filter: OptionReach = .none,
                filterStrength: OptionReach = .none, parallax: OptionReach = .none, audio: OptionReach = .none,
                position: OptionReach = .none, panX: OptionReach = .none, panY: OptionReach = .none, zoom: OptionReach = .none) {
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

    enum CodingKeys: String, CodingKey {
        case volume, rate, scaling, background, flip, fps, color, brightness, contrast, saturation, hue, filter, filterStrength, parallax
        case audio, position, panX, panY, zoom
    }

    /// What an agent before increment 6 wrote has no names of it: `none`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func reach(_ key: CodingKeys) throws -> OptionReach { try container.decodeIfPresent(OptionReach.self, forKey: key) ?? .none }
        self.init(volume: try reach(.volume), rate: try reach(.rate), scaling: try reach(.scaling), background: try reach(.background),
                  flip: try reach(.flip), fps: try reach(.fps), color: try reach(.color), brightness: try reach(.brightness),
                  contrast: try reach(.contrast), saturation: try reach(.saturation), hue: try reach(.hue), filter: try reach(.filter),
                  filterStrength: try reach(.filterStrength), parallax: try reach(.parallax), audio: try reach(.audio),
                  position: try reach(.position), panX: try reach(.panX), panY: try reach(.panY), zoom: try reach(.zoom))
    }

    /// What the options that place the picture do in the scaling mode `mode`, for a renderer
    /// whose layers place it: `position` for `fill` and `fit`, `panX`, `panY` and `zoom` for
    /// `free`; `none` for the names the mode does not use.
    public mutating func setPlacement(mode: ScalingMode, reach: OptionReach = .live) {
        position = mode == .fill || mode == .fit ? reach : .none
        let free: OptionReach = mode == .free ? reach : .none
        panX = free
        panY = free
        zoom = free
    }

    /// The same reach for `color` and its four sliders.
    public mutating func setColour(_ reach: OptionReach) {
        color = reach
        brightness = reach
        contrast = reach
        saturation = reach
        hue = reach
    }

    /// The same reach for `filter` and `filterStrength`.
    public mutating func setFilter(_ reach: OptionReach) {
        filter = reach
        filterStrength = reach
    }

    public func reach(of name: String) -> OptionReach {
        switch name {
        case "volume": return volume
        case "rate": return rate
        case "scaling": return scaling
        case "background": return background
        case "flip": return flip
        case "fps": return fps
        case "color": return color
        case "brightness": return brightness
        case "contrast": return contrast
        case "saturation": return saturation
        case "hue": return hue
        case "filter": return filter
        case "filterStrength": return filterStrength
        case "parallax": return parallax
        case "audio": return audio
        case "position": return position
        case "panX": return panX
        case "panY": return panY
        case "zoom": return zoom
        default: return .none
        }
    }
}

/// What a renderer did with a change of the options.
public struct OptionOutcome: Equatable, Sendable {
    /// What the renderer had to say about it, for `renderer.notes` (a scene that was loaded
    /// again at another size, an option that does nothing for this wallpaper).
    public var notes: [String]
    /// True when the session has to make the renderer again to show the change.
    public var needsRebuild: Bool

    public init(notes: [String] = [], needsRebuild: Bool = false) {
        self.notes = notes
        self.needsRebuild = needsRebuild
    }
}

/// Where a picture lands in a display, for the four scaling modes. Pure arithmetic, shared by
/// the renderers.
public enum ScalingGeometry {
    /// Where the picture sits (round 2 of 1.0.0): the options `position`, `panX`, `panY`, `zoom`.
    public struct Placement: Equatable, Sendable {
        public var position: Double
        public var panX: Double
        public var panY: Double
        public var zoom: Double

        public init(position: Double = 50, panX: Double = 50, panY: Double = 50, zoom: Double = 100) {
            self.position = position
            self.panX = panX
            self.panY = panY
            self.zoom = zoom
        }

        public static let centred = Placement()
    }

    /// The rectangle (in the units of `bounds`, origin at the corner of the display, centred)
    /// that a picture of `content` pixels gets in a display of `bounds`. `pixelsPerPoint` is how
    /// many display pixels one unit of `bounds` has; only `center` needs it. The rectangle can be
    /// larger than the display (`fill`, a large picture with `center`): the display crops it.
    ///
    /// `placement` moves it: `position` along the axis on which a `fill` or `fit` picture does
    /// not match the display, `zoom`, `panX` and `panY` for `free`. 0 puts the picture's left
    /// or top edge on the display's, 100 its right or bottom edge (as CSS `object-position`
    /// does). `yDown` says where the rectangle's origin is: true for the top left corner, false
    /// (a layer of AppKit) for the bottom left one.
    public static func contentRect(mode: ScalingMode, content: CGSize, bounds: CGSize, pixelsPerPoint: Double,
                                   placement: Placement = .centred, yDown: Bool = false) -> CGRect {
        let rect = centredRect(mode: mode, content: content, bounds: bounds, pixelsPerPoint: pixelsPerPoint, zoom: placement.zoom)
        func share(_ value: Double) -> CGFloat { CGFloat(min(100, max(0, value.isFinite ? value : 50)) / 100) }
        var x = rect.minX, y = rect.minY
        switch mode {
        case .fill, .fit:
            guard placement.position != 50 else { return rect }
            let dx = bounds.width - rect.width, dy = bounds.height - rect.height
            // One axis matches the display; the other is the one the position moves along.
            if abs(dx) > abs(dy) {
                x = dx * share(placement.position)
            } else if abs(dy) > 0 {
                let down = dy * share(placement.position)
                y = yDown ? down : dy - down
            }
        case .free:
            x = (bounds.width - rect.width) * share(placement.panX)
            let down = (bounds.height - rect.height) * share(placement.panY)
            y = yDown ? down : (bounds.height - rect.height) - down
        case .stretch, .center:
            return rect
        }
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    private static func centredRect(mode: ScalingMode, content: CGSize, bounds: CGSize, pixelsPerPoint: Double, zoom: Double) -> CGRect {
        guard content.width > 0, content.height > 0, bounds.width > 0, bounds.height > 0 else {
            return CGRect(origin: .zero, size: bounds)
        }
        var size = bounds
        switch mode {
        case .stretch:
            break
        case .fill:
            let factor = max(bounds.width / content.width, bounds.height / content.height)
            size = CGSize(width: content.width * factor, height: content.height * factor)
        case .fit:
            let factor = min(bounds.width / content.width, bounds.height / content.height)
            size = CGSize(width: content.width * factor, height: content.height * factor)
        case .center:
            let scale = pixelsPerPoint > 0 ? pixelsPerPoint : 1
            size = CGSize(width: content.width / scale, height: content.height / scale)
        case .free:
            let fit = min(bounds.width / content.width, bounds.height / content.height)
            let factor = fit * CGFloat(min(1000, max(10, zoom.isFinite ? zoom : 100)) / 100)
            size = CGSize(width: content.width * factor, height: content.height * factor)
        }
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// A point of the display as a position inside `rect`, between 0 and 1 on both axes, mirrored
    /// left to right when `flip`. Nil for a point outside the picture.
    public static func position(of point: CGPoint, in rect: CGRect, flip: Bool) -> CGPoint? {
        guard rect.width > 0, rect.height > 0, rect.contains(point) else { return nil }
        let x = (point.x - rect.minX) / rect.width, y = (point.y - rect.minY) / rect.height
        return CGPoint(x: flip ? 1 - x : x, y: y)
    }

    /// The size in pixels a scene host is asked to draw at, so that the agent's layer can place
    /// the frame for the scaling mode:
    ///
    /// - `fill`: the display's own size (the host covers it and crops the scene);
    /// - `fit`, `stretch` and `free`: the scene's shape, as large as fits into the display (the
    ///   host then shows all of the scene, and the layer adds bars, changes the shape or places
    ///   and enlarges it);
    /// - `center`: the scene's own size.
    ///
    /// Always within `maximum` (the largest output the host accepts), keeping the shape, times
    /// `sceneScale` (the share of the pixels scenes are drawn with), and never below 16 pixels.
    /// Without a scene size every mode is `fill`.
    public static func renderSize(mode: ScalingMode, scene: (width: Int, height: Int)?, target: (width: Int, height: Int),
                                  maximum: (width: Int, height: Int), sceneScale: Double) -> (width: Int, height: Int) {
        var width = Double(max(16, target.width)), height = Double(max(16, target.height))
        if let scene, scene.width > 0, scene.height > 0, mode != .fill {
            switch mode {
            case .fit, .stretch, .free:
                let factor = min(width / Double(scene.width), height / Double(scene.height))
                width = Double(scene.width) * factor
                height = Double(scene.height) * factor
            case .center:
                width = Double(scene.width)
                height = Double(scene.height)
            case .fill:
                break
            }
        }
        if maximum.width >= 16, maximum.height >= 16, width > Double(maximum.width) || height > Double(maximum.height) {
            let factor = min(Double(maximum.width) / width, Double(maximum.height) / height)
            width *= factor
            height *= factor
        }
        let share = sceneScale.isFinite ? min(1, max(0.1, sceneScale)) : 1
        func pixels(_ value: Double, _ limit: Int) -> Int {
            // Whole pixels, rounded down; the small addition keeps a value that is a whole number
            // but for the arithmetic (2558.9999999) from losing a pixel.
            let rounded = Int((value * share + 0.000_001).rounded(.down))
            return max(16, limit >= 16 ? min(limit, rounded) : rounded)
        }
        return (pixels(width, maximum.width), pixels(height, maximum.height))
    }
}
