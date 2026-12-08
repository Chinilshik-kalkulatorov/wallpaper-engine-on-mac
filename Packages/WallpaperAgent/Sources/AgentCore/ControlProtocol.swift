import Foundation

/// A request on the agent control socket. One JSON object per line.
///
/// Wire shape (docs/02-architecture.md, "Agent control"):
///
///     {"request":"set","path":"/abs/path/to/item-or-file","display":1,"muted":true,
///      "properties":{"speed":2.5,"showgrid":false},"allowNetwork":false,
///      "engine":"auto","options":{"volume":0.5,"scaling":"fit"}}
///     {"request":"set-properties","properties":{"speed":4},"display":1}
///     {"request":"set-options","options":{"flip":true,"fps":60},"display":1}
///     {"request":"mute","muted":true,"display":1}
///     {"request":"pause"}   {"request":"resume"}   {"request":"stop"}   {"request":"status"}
///     {"request":"quit"}
///
/// `display` is a CGDirectDisplayID and is optional everywhere: without it the request applies to
/// every display. `muted` is optional and defaults to true. `properties` maps the names of user
/// properties to values (JSON true/false, number or string); `allowNetwork` defaults to false.
/// Unknown fields are ignored so that a newer client can talk to an older agent.
///
/// Increment 4: `engine` (the scene engine: a registry name, or `auto`, the default) and
/// `options` (the playback options, `PlaybackOptions`) in `set`, and the requests `set-options`,
/// `set-playlist`, `next`, `previous` and `set-rules`:
///
///     {"request":"set-playlist","display":1,"playlist":{"name":"Evening","items":[{"key":"a","path":"/abs/a"}],
///      "order":"shuffle","mode":"timer","interval":600,"transition":"fade","transitionSeconds":1}}
///     {"request":"next","display":1}   {"request":"previous"}
///     {"request":"set-rules","rules":{"onBattery":"pause","fps":24}}
public enum ControlRequest: Equatable, Sendable {
    /// Round 3 of 1.0.0: `fade` (seconds; `"transition":"fade"` with `transitionSeconds`, capability
    /// `set-transition`) fades from the wallpaper that shows to the new one («Выцветание» for a
    /// change made in the window); `resetStorage` (capability `reset-web-storage`) empties a web
    /// page's own storage before it is loaded («Сбросить»).
    case set(path: String, display: UInt32?, muted: Bool, properties: [String: ControlValue] = [:], allowNetwork: Bool = false,
             engine: String = SceneEngines.automatic, options: OptionChanges = OptionChanges(),
             presetRoot: String? = nil, fade: Double? = nil, resetStorage: Bool = false)
    /// Changes property values of the wallpaper that is shown, while it runs.
    case setProperties(properties: [String: ControlValue], display: UInt32?)
    /// Changes playback options of the wallpaper that is shown: the names that are given.
    case setOptions(options: OptionChanges, display: UInt32?)
    /// Changes the sound of the wallpaper that is shown; the value is saved with the wallpaper.
    case mute(muted: Bool, display: UInt32?)
    /// Plays a playlist on a display (or on every display).
    case setPlaylist(playlist: PlaylistSpec, display: UInt32?)
    /// The next or previous item of the playlist, at once.
    case next(display: UInt32?)
    case previous(display: UInt32?)
    /// Changes the rules that are named.
    case setRules(rules: RuleChanges)
    /// Test hooks (`DRIFTGLASS_TEST_HOOKS=1` only): drive the clock, visibility, power, displays,
    /// the menu and the mouse button from a test. Refused as an unknown request otherwise.
    case testHook(hook: String, values: [String: ControlValue])
    /// Ends the agent like SIGTERM does: the reply is written first, the exit status is 0.
    case quit
    /// Increment 6 (capability `audio`): the audio helper asks for the system-audio permission
    /// (the system prompt). Only the owner's agent starts the helper for it.
    case audioPermission
    /// Increment 7 (capability `screensaver`): changes the screensaver's settings that are named.
    case setScreensaver(screensaver: ScreensaverChanges)
    /// Increment 7: shows the screensaver now, or ends it.
    case screensaver(action: ScreensaverAction)
    /// Increment 7 (capability `layout`): how the displays share their wallpapers.
    case setLayout(layout: DisplayLayout)
    /// Increment 11 (capability `snapshot`): takes, restores or drops the one snapshot.
    case snapshot(action: SnapshotAction)
    /// Increment 7, test hook: the number of parts the real display is split into
    /// (`DRIFTGLASS_TEST_SPLIT_DISPLAY`); only an agent started with that hook accepts it.
    case testDisplays(count: Int)
    case pause(display: UInt32?)
    case resume(display: UInt32?)
    case stop(display: UInt32?)
    /// Round 2 of 1.0.0 (capability `stop-play`): Windows «stop». Playback stops and the
    /// renderer is unloaded; the wallpaper stays chosen (the reason `stopped`).
    case stopPlayback(display: UInt32?)
    /// Capability `stop-play`: Windows «play». Ends what `stop-playback` and `pause` asked for.
    case play(display: UInt32?)
    /// Shows the saved wallpapers after a start that skipped the restore (`state.restoreSkipped`).
    case restore
    /// Round 3 of 1.0.0 (capability `app-rules`): replaces the application rules.
    case setAppRules(rules: [AppRule])
    /// Round 3 (capability `hotkeys`): replaces the hot keys.
    case setHotkeys(hotkeys: [HotkeySpec])
    /// Round 3 (capability `profiles`): saves, loads or deletes a profile. `name` is needed but for
    /// a `load` that carries the `profile` itself.
    case profile(action: ProfileAction, name: String?, profile: ProfileSpec?)
    /// Round 3 (capability `reset-web-storage`): empties the own web storage of the web wallpaper
    /// at `path`; a display that shows it loads the page again.
    case resetWebStorage(path: String)
    case status

    /// Longest accepted request line, in UTF-8 bytes: 8 MiB. A `set-playlist` with the
    /// contract's 1000 items (500 before round 2 of 1.0.0, when the limit was 4 MiB), each with
    /// a library path, options and property values, needs far more than a single `set` (about
    /// 128 bytes per item with no values at all, and a few kilobytes with many properties);
    /// 8 MiB leaves room for about 8 KB per item.
    public static let maxLineBytes = 8 << 20

    public var name: String {
        switch self {
        case .set: return "set"
        case .setProperties: return "set-properties"
        case .setOptions: return "set-options"
        case .mute: return "mute"
        case .setPlaylist: return "set-playlist"
        case .next: return "next"
        case .previous: return "previous"
        case .setRules: return "set-rules"
        case .testHook: return "test-hook"
        case .quit: return "quit"
        case .audioPermission: return "audio-permission"
        case .setScreensaver: return "set-screensaver"
        case .screensaver: return "screensaver"
        case .setLayout: return "set-layout"
        case .snapshot: return "snapshot"
        case .testDisplays: return "test-displays"
        case .pause: return "pause"
        case .resume: return "resume"
        case .stop: return "stop"
        case .stopPlayback: return "stop-playback"
        case .play: return "play"
        case .restore: return "restore"
        case .setAppRules: return "set-app-rules"
        case .setHotkeys: return "set-hotkeys"
        case .profile: return "profile"
        case .resetWebStorage: return "reset-web-storage"
        case .status: return "status"
        }
    }
}

/// What `{"request":"snapshot","action":...}` asks for (capability `snapshot`).
public enum SnapshotAction: String, Equatable, Sendable, CaseIterable {
    /// Keep what the agent would save now: per display the wallpaper or the playlist with its
    /// position and clocks, and the layout. It replaces a snapshot that is held.
    case take
    /// Put the displays back to what the snapshot holds, the way a start restores. The
    /// snapshot stays (a second `restore` does the same again).
    case restore
    /// Forget the snapshot. Never an error.
    case drop
}

/// What `{"request":"screensaver","action":...}` asks for.
public enum ScreensaverAction: String, Equatable, Sendable, CaseIterable {
    /// Show it now (the app's «Показать сейчас», the menu's «Показать заставку»). Input within
    /// the first 0.5 s does not end it.
    case start
    /// End it, when it shows.
    case stop
}

public struct RequestError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    /// The code the reply carries: `bad-request` for a line that is not a usable request, and
    /// `invalid-property` for an option value out of range.
    public let code: ErrorCode
    public init(_ message: String, code: ErrorCode = .badRequest) {
        self.message = message
        self.code = code
    }
    public var description: String { message }
}

extension ControlRequest {
    /// Parses one request line. Never throws: a malformed line becomes a `RequestError` whose text is
    /// sent back to the client.
    public static func parse(line: String) -> Result<ControlRequest, RequestError> {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.utf8.count > maxLineBytes {
            return .failure(RequestError("request line is longer than \(maxLineBytes) bytes"))
        }
        if trimmed.isEmpty {
            return .failure(RequestError("empty request"))
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [])
        } catch {
            return .failure(RequestError("request is not valid JSON"))
        }
        guard let object = parsed as? [String: Any] else {
            return .failure(RequestError("request must be a JSON object"))
        }
        guard let rawName = object["request"] else {
            return .failure(RequestError("missing field \"request\""))
        }
        guard let name = rawName as? String else {
            return .failure(RequestError("field \"request\" must be a string"))
        }

        let display: UInt32?
        switch displayID(from: object["display"]) {
        case .success(let value): display = value
        case .failure(let error): return .failure(error)
        }

        switch name {
        case "set":
            guard let rawPath = object["path"] else {
                return .failure(RequestError("\"set\" needs a \"path\""))
            }
            guard let path = rawPath as? String, !path.isEmpty else {
                return .failure(RequestError("field \"path\" must be a non-empty string"))
            }
            guard path.hasPrefix("/") else {
                return .failure(RequestError("field \"path\" must be an absolute path"))
            }
            var muted = true
            if let rawMuted = object["muted"], !(rawMuted is NSNull) {
                guard let number = rawMuted as? NSNumber, isBoolean(number) else {
                    return .failure(RequestError("field \"muted\" must be true or false"))
                }
                muted = number.boolValue
            }
            var allowNetwork = false
            if let rawAllow = object["allowNetwork"], !(rawAllow is NSNull) {
                guard let number = rawAllow as? NSNumber, isBoolean(number) else {
                    return .failure(RequestError("field \"allowNetwork\" must be true or false"))
                }
                allowNetwork = number.boolValue
            }
            var properties: [String: ControlValue] = [:]
            if let rawProperties = object["properties"], !(rawProperties is NSNull) {
                switch propertyValues(from: rawProperties) {
                case .success(let values): properties = values
                case .failure(let error): return .failure(error)
                }
            }
            var engine = SceneEngines.automatic
            if let rawEngine = object["engine"], !(rawEngine is NSNull) {
                guard let name = rawEngine as? String, !name.isEmpty else {
                    return .failure(RequestError("field \"engine\" must be the name of a scene engine or \"\(SceneEngines.automatic)\""))
                }
                engine = name.lowercased()
            }
            var options = OptionChanges()
            if let rawOptions = object["options"], !(rawOptions is NSNull) {
                switch OptionChanges.parse(rawOptions) {
                // A null here means the default, as an absent name does.
                case .success(let changes): options = changes.withoutResets
                case .failure(let failure): return .failure(RequestError(failure.message, code: failure.code))
                }
            }
            var presetRoot: String?
            if let rawRoot = object["presetRoot"], !(rawRoot is NSNull) {
                switch Self.presetRoot(from: rawRoot) {
                case .success(let root): presetRoot = root
                case .failure(let error): return .failure(error)
                }
            }
            var fade: Double?
            switch Self.transition(from: object) {
            case .success(let seconds): fade = seconds
            case .failure(let error): return .failure(error)
            }
            var resetStorage = false
            if let raw = object["resetStorage"], !(raw is NSNull) {
                guard let number = raw as? NSNumber, isBoolean(number) else {
                    return .failure(RequestError("field \"resetStorage\" must be true or false"))
                }
                resetStorage = number.boolValue
            }
            return .success(.set(path: path, display: display, muted: muted, properties: properties, allowNetwork: allowNetwork,
                                 engine: engine, options: options, presetRoot: presetRoot, fade: fade, resetStorage: resetStorage))
        case "set-options":
            guard let rawOptions = object["options"], !(rawOptions is NSNull) else {
                return .failure(RequestError("\"set-options\" needs \"options\""))
            }
            switch OptionChanges.parse(rawOptions) {
            case .success(let changes):
                guard !changes.isEmpty else { return .failure(RequestError("\"options\" names no option")) }
                return .success(.setOptions(options: changes, display: display))
            case .failure(let failure):
                return .failure(RequestError(failure.message, code: failure.code))
            }
        case "set-properties":
            guard let rawProperties = object["properties"], !(rawProperties is NSNull) else {
                return .failure(RequestError("\"set-properties\" needs \"properties\""))
            }
            switch propertyValues(from: rawProperties) {
            case .success(let values):
                guard !values.isEmpty else {
                    return .failure(RequestError("\"properties\" names no property"))
                }
                return .success(.setProperties(properties: values, display: display))
            case .failure(let error):
                return .failure(error)
            }
        case "mute":
            guard let rawMuted = object["muted"], !(rawMuted is NSNull) else {
                return .failure(RequestError("\"mute\" needs \"muted\" (true or false)"))
            }
            guard let number = rawMuted as? NSNumber, isBoolean(number) else {
                return .failure(RequestError("field \"muted\" must be true or false"))
            }
            return .success(.mute(muted: number.boolValue, display: display))
        case "set-playlist":
            guard let rawPlaylist = object["playlist"], !(rawPlaylist is NSNull) else {
                return .failure(RequestError("\"set-playlist\" needs \"playlist\""))
            }
            switch PlaylistSpec.parse(rawPlaylist) {
            case .success(let spec): return .success(.setPlaylist(playlist: spec, display: display))
            case .failure(let failure): return .failure(RequestError(failure.message, code: failure.code))
            }
        case "next":
            return .success(.next(display: display))
        case "previous":
            return .success(.previous(display: display))
        case "set-rules":
            guard let rawRules = object["rules"], !(rawRules is NSNull) else {
                return .failure(RequestError("\"set-rules\" needs \"rules\""))
            }
            switch RuleChanges.parse(rawRules) {
            case .success(let changes): return .success(.setRules(rules: changes))
            case .failure(let failure): return .failure(RequestError(failure.message, code: failure.code))
            }
        case "test-hook":
            guard let hook = object["hook"] as? String, !hook.isEmpty else {
                return .failure(RequestError("\"test-hook\" needs \"hook\" (a string)"))
            }
            var values: [String: ControlValue] = [:]
            for (key, raw) in object where key != "request" && key != "hook" && key != "display" {
                guard let value = ControlValue(jsonObject: raw) else {
                    return .failure(RequestError("the value of \"\(key)\" must be true, false, a number or a string"))
                }
                values[key] = value
            }
            if let display { values["display"] = .number(Double(display)) }
            return .success(.testHook(hook: hook, values: values))
        case "set-screensaver":
            guard let rawSettings = object["screensaver"], !(rawSettings is NSNull) else {
                return .failure(RequestError("\"set-screensaver\" needs \"screensaver\""))
            }
            switch ScreensaverChanges.parse(rawSettings) {
            case .success(let changes): return .success(.setScreensaver(screensaver: changes))
            case .failure(let failure): return .failure(RequestError(failure.message, code: failure.code))
            }
        case "screensaver":
            let known = ScreensaverAction.allCases.map(\.rawValue).joined(separator: " or ")
            guard let text = object["action"] as? String, let action = ScreensaverAction(rawValue: text) else {
                return .failure(RequestError("\"screensaver\" needs \"action\": \(known)"))
            }
            return .success(.screensaver(action: action))
        case "set-layout":
            let known = DisplayLayout.allCases.map(\.rawValue).joined(separator: ", ")
            guard let raw = object["layout"], !(raw is NSNull) else {
                return .failure(RequestError("\"set-layout\" needs \"layout\": \(known)"))
            }
            guard let text = raw as? String, let layout = DisplayLayout(rawValue: text) else {
                return .failure(RequestError("field \"layout\" takes \(known), not \(raw)"))
            }
            return .success(.setLayout(layout: layout))
        case "snapshot":
            let known = SnapshotAction.allCases.map(\.rawValue).joined(separator: ", ")
            guard let text = object["action"] as? String, let action = SnapshotAction(rawValue: text) else {
                return .failure(RequestError("\"snapshot\" needs \"action\": \(known)"))
            }
            return .success(.snapshot(action: action))
        case "test-displays":
            let range = SplitDisplays.requestRange
            guard let number = object["count"] as? NSNumber, !isBoolean(number), number.doubleValue == number.doubleValue.rounded(),
                  range.contains(number.intValue) else {
                return .failure(RequestError("\"test-displays\" needs \"count\": a whole number from \(range.lowerBound) to \(range.upperBound)"))
            }
            return .success(.testDisplays(count: number.intValue))
        case "quit":
            return .success(.quit)
        case "audio-permission":
            return .success(.audioPermission)
        case "pause":
            return .success(.pause(display: display))
        case "resume":
            return .success(.resume(display: display))
        case "stop":
            return .success(.stop(display: display))
        case "stop-playback":
            return .success(.stopPlayback(display: display))
        case "play":
            return .success(.play(display: display))
        case "restore":
            return .success(.restore)
        case "set-app-rules":
            guard let raw = object["rules"], !(raw is NSNull) else {
                return .failure(RequestError("\"set-app-rules\" needs \"rules\" (an array; an empty one removes every rule)"))
            }
            switch AppRule.parseList(raw) {
            case .success(let rules): return .success(.setAppRules(rules: rules))
            case .failure(let failure): return .failure(RequestError(failure.message, code: failure.code))
            }
        case "set-hotkeys":
            guard let raw = object["hotkeys"], !(raw is NSNull) else {
                return .failure(RequestError("\"set-hotkeys\" needs \"hotkeys\" (an array; an empty one removes every hot key)"))
            }
            switch HotkeySpec.parseList(raw) {
            case .success(let hotkeys): return .success(.setHotkeys(hotkeys: hotkeys))
            case .failure(let failure): return .failure(RequestError(failure.message, code: failure.code))
            }
        case "profile":
            let known = ProfileAction.allCases.map(\.rawValue).joined(separator: ", ")
            guard let text = object["action"] as? String, let action = ProfileAction(rawValue: text) else {
                return .failure(RequestError("\"profile\" needs \"action\": \(known)"))
            }
            var name: String?
            if let raw = object["name"], !(raw is NSNull) {
                guard let text = raw as? String else { return .failure(RequestError("field \"name\" of a profile must be a string")) }
                if let problem = ProfileSpec.nameProblem(text) { return .failure(RequestError(problem, code: .invalidProperty)) }
                name = text
            }
            var profile: ProfileSpec?
            if let raw = object["profile"], !(raw is NSNull) {
                guard action == .load else { return .failure(RequestError("only the action load takes \"profile\"")) }
                switch ProfileSpec.parse(raw) {
                case .success(let parsed): profile = parsed
                case .failure(let failure): return .failure(RequestError("profile: " + failure.message, code: failure.code))
                }
            }
            guard name != nil || profile != nil else {
                return .failure(RequestError("\"profile\" needs \"name\"" + (action == .load ? " (or \"profile\")" : "")))
            }
            return .success(.profile(action: action, name: name, profile: profile))
        case "reset-web-storage":
            guard let path = object["path"] as? String, !path.isEmpty else {
                return .failure(RequestError("\"reset-web-storage\" needs \"path\": the web wallpaper's item folder"))
            }
            guard path.hasPrefix("/") else { return .failure(RequestError("field \"path\" must be an absolute path")) }
            return .success(.resetWebStorage(path: path))
        case "status":
            return .success(.status)
        default:
            return .failure(RequestError("unknown request \"\(name)\" (known: set, set-properties, set-options, mute, set-playlist, next, previous, set-rules, audio-permission, set-screensaver, screensaver, set-layout, snapshot, pause, resume, stop, stop-playback, play, restore, set-app-rules, set-hotkeys, profile, reset-web-storage, status, quit)"))
        }
    }

    /// The request as one JSON line without the trailing newline.
    public func encodedLine() -> String {
        var object: [String: Any] = ["request": name]
        switch self {
        case .set(let path, let display, let muted, let properties, let allowNetwork, let engine, let options, let presetRoot, let fade,
                  let resetStorage):
            object["path"] = path
            if let fade {
                object["transition"] = PlaylistTransition.fade.rawValue
                object["transitionSeconds"] = fade
            }
            if resetStorage { object["resetStorage"] = true }
            if let presetRoot { object["presetRoot"] = presetRoot }
            object["muted"] = muted
            if let display { object["display"] = Int(display) }
            // Left out when they say nothing, so the line stays the one an older agent knows.
            if !properties.isEmpty { object["properties"] = properties.mapValues(\.jsonObject) }
            if allowNetwork { object["allowNetwork"] = true }
            if engine != SceneEngines.automatic { object["engine"] = engine }
            if !options.isEmpty { object["options"] = options.jsonObject }
        case .setOptions(let options, let display):
            object["options"] = options.jsonObject
            if let display { object["display"] = Int(display) }
        case .setProperties(let properties, let display):
            object["properties"] = properties.mapValues(\.jsonObject)
            if let display { object["display"] = Int(display) }
        case .mute(let muted, let display):
            object["muted"] = muted
            if let display { object["display"] = Int(display) }
        case .setPlaylist(let playlist, let display):
            object["playlist"] = playlist.jsonObject
            if let display { object["display"] = Int(display) }
        case .setRules(let rules):
            object["rules"] = rules.jsonObject
        case .setScreensaver(let changes):
            object["screensaver"] = changes.jsonObject
        case .screensaver(let action):
            object["action"] = action.rawValue
        case .snapshot(let action):
            object["action"] = action.rawValue
        case .setLayout(let layout):
            object["layout"] = layout.rawValue
        case .testDisplays(let count):
            object["count"] = count
        case .testHook(let hook, let values):
            object["hook"] = hook
            for (key, value) in values { object[key] = value.jsonObject }
        case .pause(let display), .resume(let display), .stop(let display), .next(let display), .previous(let display),
             .stopPlayback(let display), .play(let display):
            if let display { object["display"] = Int(display) }
        case .setAppRules(let rules):
            object["rules"] = rules.map(\.jsonObject)
        case .setHotkeys(let hotkeys):
            object["hotkeys"] = hotkeys.map(\.jsonObject)
        case .profile(let action, let name, let profile):
            object["action"] = action.rawValue
            if let name { object["name"] = name }
            if let profile { object["profile"] = profile.jsonObject }
        case .resetWebStorage(let path):
            object["path"] = path
        case .status, .quit, .audioPermission, .restore:
            break
        }
        // The dictionary only holds strings, booleans and finite numbers, so serialization cannot fail.
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// `transition` and `transitionSeconds` of a `set` (round 3 of 1.0.0, capability
    /// `set-transition`): the seconds of a fade, nil for none. The names, values and range are
    /// those of a playlist.
    static func transition(from object: [String: Any]) -> Result<Double?, RequestError> {
        var transition = PlaylistTransition.none
        if let raw = object["transition"], !(raw is NSNull) {
            guard let text = raw as? String, let parsed = PlaylistTransition(rawValue: text) else {
                return .failure(RequestError("field \"transition\" takes none or fade"))
            }
            transition = parsed
        }
        guard let raw = object["transitionSeconds"], !(raw is NSNull) else {
            return .success(transition == .fade ? PlaylistSpec.defaultTransitionSeconds : nil)
        }
        let range = PlaylistSpec.transitionRange
        guard let number = raw as? NSNumber, !isBoolean(number), number.doubleValue.isFinite, range.contains(number.doubleValue) else {
            return .failure(RequestError("\"transitionSeconds\" takes a number from \(range.lowerBound) to \(Int(range.upperBound))", code: .invalidProperty))
        }
        guard transition == .fade else { return .failure(RequestError("\"transitionSeconds\" needs \"transition\": \"fade\"")) }
        return .success(number.doubleValue)
    }

    /// `presetRoot` of a `set`, of a playlist item or of the screensaver's item (capability
    /// `preset-files`): the absolute path of a preset's folder, the one that holds `files/`.
    static func presetRoot(from raw: Any) -> Result<String, RequestError> {
        guard let text = raw as? String, !text.isEmpty else {
            return .failure(RequestError("field \"presetRoot\" must be a non-empty string"))
        }
        guard text.hasPrefix("/") else {
            return .failure(RequestError("field \"presetRoot\" must be an absolute path"))
        }
        guard text.utf8.count <= 4096, !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return .failure(RequestError("field \"presetRoot\" is not a usable path"))
        }
        return .success(text)
    }

    /// Most property values one request may carry.
    public static let maxProperties = 512

    /// `{"name": true | number | "text"}`. Anything else (null, an array, an object) is refused
    /// here, so a property value always has one of the three types the agent can validate.
    static func propertyValues(from raw: Any) -> Result<[String: ControlValue], RequestError> {
        guard let object = raw as? [String: Any] else {
            return .failure(RequestError("field \"properties\" must be an object of name and value pairs"))
        }
        guard object.count <= maxProperties else {
            return .failure(RequestError("field \"properties\" holds more than \(maxProperties) values"))
        }
        var values: [String: ControlValue] = [:]
        for (name, rawValue) in object {
            guard !name.isEmpty else {
                return .failure(RequestError("a property name is empty"))
            }
            guard let value = ControlValue(jsonObject: rawValue) else {
                return .failure(RequestError("the value of property \"\(name)\" must be true, false, a number or a string"))
            }
            values[name] = value
        }
        return .success(values)
    }

    private static func displayID(from raw: Any?) -> Result<UInt32?, RequestError> {
        guard let raw, !(raw is NSNull) else { return .success(nil) }
        guard let number = raw as? NSNumber, !isBoolean(number) else {
            return .failure(RequestError("field \"display\" must be a non-negative integer"))
        }
        let value = number.doubleValue
        guard value >= 0, value <= Double(UInt32.max), value.rounded() == value else {
            return .failure(RequestError("field \"display\" must be a non-negative integer"))
        }
        return .success(UInt32(value))
    }
}

// MARK: - Property values

/// A value of a user property as it travels over the control socket: a JSON boolean, number or
/// string. A colour is the string "r g b" with components from 0 to 1, as Wallpaper Engine writes it.
public enum ControlValue: Equatable, Sendable {
    case bool(Bool)
    case number(Double)
    case string(String)

    /// From a value produced by `JSONSerialization`. Nil for null, arrays, objects and numbers
    /// that are not finite.
    public init?(jsonObject: Any) {
        if let number = jsonObject as? NSNumber {
            if ControlRequest.isBoolean(number) {
                self = .bool(number.boolValue)
            } else {
                let value = number.doubleValue
                guard value.isFinite else { return nil }
                self = .number(value)
            }
        } else if let text = jsonObject as? String {
            self = .string(text)
        } else {
            return nil
        }
    }

    /// For `JSONSerialization`. A whole number is written without a fraction.
    public var jsonObject: Any {
        switch self {
        case .bool(let value): return value
        case .number(let value):
            if value == value.rounded(), abs(value) < 9.0e15 { return Int64(value) }
            return value
        case .string(let value): return value
        }
    }

    /// For messages and the text output of the client.
    public var displayText: String {
        switch self {
        case .bool(let value): return value ? "true" : "false"
        case .number(let value):
            if value == value.rounded(), abs(value) < 9.0e15 { return String(Int64(value)) }
            return String(value)
        case .string(let value): return "\"\(value)\""
        }
    }
}

extension ControlValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "a property value must be a boolean, a number or a string")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if value == value.rounded(), abs(value) < 9.0e15 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        }
    }
}

/// One declared user property of the wallpaper that is shown, with its effective value.
public struct PropertyState: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var label: String
        public var value: ControlValue

        public init(label: String, value: ControlValue) {
            self.label = label
            self.value = value
        }
    }

    public var name: String
    /// The type as Wallpaper Engine names it: color, slider, bool, combo, textinput, text, file,
    /// directory, scenetexture, usershortcut, group or unknown.
    public var type: String
    /// The label, with a `ui_` token resolved through the item's own localization table.
    public var label: String
    /// True when `set` and `set-properties` accept a value for it.
    public var settable: Bool
    /// The value in force: the override when there is one, otherwise the preset's value, otherwise
    /// the default of the item. Absent for a property without a value (a heading, a label).
    public var value: ControlValue?
    /// The default from `project.json`.
    public var defaultValue: ControlValue?
    /// Where `value` comes from: default, preset or override.
    public var source: String
    public var min: Double?
    public var max: Double?
    public var step: Double?
    /// Sliders only: true when the slider takes fractions, false when it takes whole numbers only
    /// (Wallpaper Engine's `fraction` flag; see `PropertySet.validate`).
    public var fraction: Bool?
    public var options: [Option]?

    public init(name: String, type: String, label: String, settable: Bool, value: ControlValue?,
                defaultValue: ControlValue?, source: String, min: Double? = nil, max: Double? = nil,
                step: Double? = nil, fraction: Bool? = nil, options: [Option]? = nil) {
        self.fraction = fraction
        self.name = name
        self.type = type
        self.label = label
        self.settable = settable
        self.value = value
        self.defaultValue = defaultValue
        self.source = source
        self.min = min
        self.max = max
        self.step = step
        self.options = options
    }
}

// MARK: - Reply and state

/// What is being shown on one display.
public struct WallpaperState: Codable, Equatable, Sendable {
    /// The path given in the `set` request (item folder or media file).
    public var source: String
    /// "video", "web" or "scene".
    public var kind: String
    public var title: String
    /// The payload named by the item: the media file of a video, the entry page of a web
    /// wallpaper, the package or the scene file of a scene.
    public var media: String
    /// Video: the file handed to AVFoundation (the media file itself, or its remuxed copy in the
    /// cache). Web: the entry page again.
    ///
    /// The fields from here to `loopCount` describe a video. For a web wallpaper they are present
    /// with neutral values (false, "", 0) so that a client written for version 1 still decodes
    /// the reply; `position` is then the time since the page was loaded.
    public var playbackFile: String
    public var remuxed: Bool
    public var muted: Bool
    public var codec: String
    public var videoWidth: Int
    public var videoHeight: Int
    public var frameRate: Double
    public var duration: Double
    /// Current time inside the loop, in seconds.
    public var position: Double
    /// Completed loops since the wallpaper was set.
    public var loopCount: Int

    // Added in version 2. All optional, so a version 1 reply still decodes.

    /// The preview picture named by the item, when it exists inside the item folder.
    public var preview: String?
    /// For a preset: the Workshop id it depends on and the folder of that item.
    public var preset: PresetState?
    /// True when this wallpaper may load from the network (web wallpapers only).
    public var allowNetwork: Bool?
    /// The declared user properties with their effective values, in the order of the item.
    public var properties: [PropertyState]?
    /// What was skipped or assumed while the item and its properties were read.
    public var issues: [String]?
    /// What the renderer reports about itself: health, helper processes, and for a web wallpaper
    /// the page, the network block and the Wallpaper Engine API. Nil while `unloaded`.
    public var renderer: RendererStatus?
    /// Present while the renderer has been unloaded during a hold because it kept using the CPU
    /// although nobody could see it: the reason. The wallpaper stays chosen and is loaded again as
    /// soon as it has to be seen (it plays, or the owner's pause becomes visible).
    public var unloaded: String?

    // Added in increment 4 (capabilities `options` and `scene-engines`).

    /// The playback options in force, every name present.
    public var options: PlaybackOptions?
    /// For each option what a change does for this wallpaper and its renderer: `live`, `reload`
    /// or `none`.
    public var optionSupport: OptionSupport?
    /// Scenes only: what the `set` asked for, an engine name or `auto`. The engine that shows
    /// the scene is `renderer.scene.engine`.
    public var engine: String?
    /// The option names that were set explicitly (the others have their default; `fps` then
    /// follows the rule), so a client can tell a chosen value from a default.
    public var optionsSet: [String]?
    /// The client's key of the playlist item this is, when a playlist shows it.
    public var playlistKey: String?
    /// Increment 6 (capability `audio`): the wallpaper reads sound (a web page registered an
    /// audio listener; a scene whose host reported that it reads the spectrum).
    public var readsAudio: Bool?
    /// Increment 11 (capability `preset-files`): the preset folder whose `files/` a web wallpaper
    /// is served as a second root. Absent for a wallpaper that has none.
    public var presetRoot: String?
    /// Round 2 of 1.0.0 (capability `stop-play` and `playback-rules`): present while playback is
    /// stopped and the renderer unloaded: `user` (`stop-playback`) or the names of the rules that
    /// stop it (`rule: whenCovered`). `unloaded` carries the same in words.
    public var stopped: String?
    /// Capability `playback-rules`: true while a rule (or the rule `audioOutput`) silences the
    /// wallpaper although its own switch `muted` is off.
    public var mutedByRule: Bool?

    public init(source: String, kind: String, title: String, media: String, playbackFile: String,
                remuxed: Bool, muted: Bool, codec: String, videoWidth: Int, videoHeight: Int,
                frameRate: Double, duration: Double, position: Double, loopCount: Int,
                preview: String? = nil, preset: PresetState? = nil, allowNetwork: Bool? = nil,
                properties: [PropertyState]? = nil, issues: [String]? = nil, renderer: RendererStatus? = nil,
                unloaded: String? = nil, options: PlaybackOptions? = nil, optionSupport: OptionSupport? = nil,
                engine: String? = nil, optionsSet: [String]? = nil, playlistKey: String? = nil) {
        self.optionsSet = optionsSet
        self.playlistKey = playlistKey
        self.options = options
        self.optionSupport = optionSupport
        self.engine = engine
        self.unloaded = unloaded
        self.preview = preview
        self.preset = preset
        self.allowNetwork = allowNetwork
        self.properties = properties
        self.issues = issues
        self.renderer = renderer
        self.source = source
        self.kind = kind
        self.title = title
        self.media = media
        self.playbackFile = playbackFile
        self.remuxed = remuxed
        self.muted = muted
        self.codec = codec
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.frameRate = frameRate
        self.duration = duration
        self.position = position
        self.loopCount = loopCount
    }
}

/// A preset is a set of property values for another item.
public struct PresetState: Codable, Equatable, Sendable {
    /// The Workshop id of the item the preset is built on.
    public var dependency: String
    /// The folder of that item, where the agent found it.
    public var base: String

    public init(dependency: String, base: String) {
        self.dependency = dependency
        self.base = base
    }
}

public struct DisplayState: Codable, Equatable, Sendable {
    /// CGDirectDisplayID.
    public var id: UInt32
    public var uuid: String?
    public var name: String
    /// Screen frame size in points.
    public var pointWidth: Int
    public var pointHeight: Int
    /// Scale of the video layer (pixels per point), capped so the layer never exceeds the panel.
    public var layerScale: Double
    /// Size of the video layer in pixels: point size times `layerScale`.
    public var layerPixelWidth: Int
    public var layerPixelHeight: Int
    /// CGWindowID of the wallpaper window, for `CGWindowListCopyWindowInfo` lookups.
    public var windowNumber: Int?
    public var windowVisible: Bool
    public var wallpaper: WallpaperState?
    /// True only while the player is really advancing (rate is not zero and the item is ready).
    public var playing: Bool
    /// Why playback is held. Empty while playing. Values: user, occluded, locked, display-asleep,
    /// system-asleep, session-inactive, battery, low-power, and since increment 7 screensaver.
    public var pauseReasons: [String]
    /// The last failure on this display, if the current state is the result of one.
    public var error: String?
    /// The code of `error` (`ErrorCode`), when the agent knows it. Added in increment 4 so that
    /// the Russian menu can say what went wrong without showing the English text.
    public var errorCode: String?
    /// The playlist this display plays (capability `playlist`).
    public var playlist: PlaylistState?
    /// True while the wallpaper window is covered (or on another Space), whatever the rule
    /// `pauseWhenCovered` makes of it. Absent while nothing is shown.
    public var covered: Bool?
    /// Increment 7 (capability `layout`): where the display is, in AppKit's global points (origin
    /// at the lower-left corner of the main display, y up, as `NSScreen.frame`).
    public var frame: DisplayFrame?
    /// Its pixels: the panel's when known, else points times the backing scale.
    public var pixels: PixelSize?
    public var main: Bool?
    public var builtin: Bool?
    /// Beyond the contract: in the layout `span`, the part of the bounding box this display shows,
    /// in points from the box's top-left corner (y down). Absent in the other layouts.
    public var spanPart: DisplayFrame?
    /// Round 2 of 1.0.0 (capability `playback-rules`): what the rules look at on this display
    /// and what they make of it now.
    public var playback: PlaybackRuleState?

    public init(id: UInt32, uuid: String?, name: String, pointWidth: Int, pointHeight: Int,
                layerScale: Double, layerPixelWidth: Int, layerPixelHeight: Int, windowNumber: Int?,
                windowVisible: Bool, wallpaper: WallpaperState?, playing: Bool, pauseReasons: [String],
                error: String?, playlist: PlaylistState? = nil, covered: Bool? = nil) {
        self.playlist = playlist
        self.covered = covered
        self.id = id
        self.uuid = uuid
        self.name = name
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.layerScale = layerScale
        self.layerPixelWidth = layerPixelWidth
        self.layerPixelHeight = layerPixelHeight
        self.windowNumber = windowNumber
        self.windowVisible = windowVisible
        self.wallpaper = wallpaper
        self.playing = playing
        self.pauseReasons = pauseReasons
        self.error = error
    }
}

public struct AgentState: Codable, Equatable, Sendable {
    /// Version of these message shapes.
    public var version: Int
    public var pid: Int32
    /// Name of the window level in use: desktop, desktop+1 or below-icons.
    public var level: String
    /// The numeric CGWindowLevel behind that name on this system.
    public var levelValue: Int
    public var displays: [DisplayState]
    public var process: ProcessStats
    /// What this agent really does (`AgentCapability`): "video", "web", "scene", "set-properties",
    /// "mute", "error-codes", "restart-safe". A client must not use a feature whose name is
    /// absent. Absent altogether in replies of agents older than 0.3.
    public var capabilities: [String]?
    /// Present when this start did not show the saved wallpaper because the agent had ended
    /// abnormally twice in a row within a minute of starting: the reason. The saved choice stays;
    /// a `set` shows a wallpaper again and removes this.
    public var restoreSkipped: String?
    /// The scene engines the agent knows, in order of preference, each with whether its host
    /// executable was found (capability `scene-engines`). Absent in replies of agents older
    /// than 0.4.
    public var sceneEngines: [SceneEngineState]?
    /// The rules in force, every name present (capability `rules`).
    public var rules: AgentRules?
    /// What the power rules look at: on battery, Low Power Mode (capability `rules`).
    public var power: PowerState?
    /// What the agent did with the mouse button so far (capability `clicks`).
    public var clicks: ClickState?
    /// Audio response (capability `audio`).
    public var audio: AudioStatus?
    /// The screensaver (capability `screensaver`, increment 7).
    public var screensaver: ScreensaverStatus?
    /// How the displays share their wallpapers (capability `layout`): separate, clone or span.
    public var layout: String?
    /// Beyond the contract: in the layout `span`, the bounding box and what it is drawn at.
    public var span: SpanState?
    /// Beyond the contract: how many changes of the displays the agent has acted on (several
    /// notifications within 0.5 s count once).
    public var displayChanges: Int?
    /// Beyond the contract: the number of parts of the test hook `DRIFTGLASS_TEST_SPLIT_DISPLAY`;
    /// absent without it.
    public var testSplitDisplays: Int?
    /// Increment 11 (capability `snapshot`): present while a snapshot is held.
    public var snapshot: SnapshotState?
    /// Increment 11 (capability `steam-row`): what the row helper said the last time it ran.
    public var steamRow: SteamRowStatus?
    /// Round 2 of 1.0.0 (capability `playback-rules`): true while the window application runs,
    /// so that no rule unloads a renderer (a `stop` of a rule holds like `pause`).
    public var windowAppOpen: Bool?
    /// Capability `catalogue`: what the agent read from `agent-catalog.json` for its menu.
    public var catalogue: CatalogueState?
    /// Round 3 of 1.0.0 (capability `app-rules`): the application rules in their order, and the
    /// one that holds now (absent while none does).
    public var appRules: [AppRule]?
    public var activeAppRule: ActiveAppRuleState?
    /// Round 3 (capability `hotkeys`): the hot keys and whether each is registered; who registers
    /// them (`system`, or `test` for any agent but the owner's own).
    public var hotkeys: [HotkeyState]?
    public var hotkeyRegistrar: String?
    /// Round 3 (capability `profiles`): the profiles that can be loaded by name.
    public var profiles: [ProfileSummary]?

    /// 2 since web wallpapers and user properties: `set` takes `properties` and `allowNetwork`,
    /// `set-properties` exists, and a wallpaper carries `preview`, `preset`, `allowNetwork`,
    /// `properties`, `issues` and `renderer`. Everything a version 1 client reads is unchanged.
    /// Still 2 with the additions of increment 3 (`capabilities`, `restoreSkipped`, the `mute`
    /// and `quit` requests, `code` in failed replies, scene wallpapers): a client finds out what
    /// an agent does from `capabilities`, not from a version number.
    public static let currentVersion = 2

    public init(version: Int = AgentState.currentVersion, pid: Int32, level: String, levelValue: Int,
                displays: [DisplayState], process: ProcessStats,
                capabilities: [String]? = AgentCapability.allCases.map(\.rawValue), restoreSkipped: String? = nil,
                sceneEngines: [SceneEngineState]? = nil, rules: AgentRules? = nil, power: PowerState? = nil,
                clicks: ClickState? = nil, audio: AudioStatus? = nil, screensaver: ScreensaverStatus? = nil,
                layout: String? = nil, span: SpanState? = nil, displayChanges: Int? = nil, testSplitDisplays: Int? = nil,
                snapshot: SnapshotState? = nil, steamRow: SteamRowStatus? = nil, windowAppOpen: Bool? = nil,
                catalogue: CatalogueState? = nil) {
        self.windowAppOpen = windowAppOpen
        self.catalogue = catalogue
        self.snapshot = snapshot
        self.steamRow = steamRow
        self.layout = layout
        self.span = span
        self.displayChanges = displayChanges
        self.testSplitDisplays = testSplitDisplays
        self.screensaver = screensaver
        self.audio = audio
        self.rules = rules
        self.power = power
        self.clicks = clicks
        self.sceneEngines = sceneEngines
        self.capabilities = capabilities
        self.restoreSkipped = restoreSkipped
        self.version = version
        self.pid = pid
        self.level = level
        self.levelValue = levelValue
        self.displays = displays
        self.process = process
    }
}

/// The single reply to a request: `ok`, an `error` string and its `code` when it failed, and the
/// current state.
public struct ControlReply: Codable, Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    /// The stable code of the failure (`ErrorCode`), next to `error`. A string, so that a client
    /// can read a code that is newer than itself. Absent when `ok` is true and in replies of
    /// agents older than 0.3.
    public var code: String?
    public var state: AgentState
    /// Only in the reply to the test hook `menu`: the entries of the menu-bar item.
    public var menu: [MenuEntry]?
    /// Only in the reply to the test hook `menu-click`: what the click would have opened (a
    /// test never opens an application or an address).
    public var opens: MenuOpening?
    /// Round 3 of 1.0.0: only in the reply to `profile save`: the profile that was saved, for the
    /// window application to keep (its library, the catalogue file).
    public var profile: ProfileSpec?

    public init(ok: Bool, error: String?, code: String? = nil, state: AgentState, menu: [MenuEntry]? = nil,
                opens: MenuOpening? = nil, profile: ProfileSpec? = nil) {
        self.profile = profile
        self.opens = opens
        self.ok = ok
        self.error = error
        self.code = code
        self.state = state
        self.menu = menu
    }

    public init(failure: Failure?, state: AgentState, menu: [MenuEntry]? = nil, opens: MenuOpening? = nil, profile: ProfileSpec? = nil) {
        self.init(ok: failure == nil, error: failure?.message, code: failure?.code.rawValue, state: state, menu: menu, opens: opens,
                  profile: profile)
    }

    /// The reply as one JSON line without the trailing newline.
    public func encodedLine() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else {
            // Only reachable if a number is not finite; say so instead of sending nothing.
            return "{\"ok\":false,\"error\":\"the agent could not encode its reply\",\"code\":\"internal\"}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(line: String) throws -> ControlReply {
        try JSONDecoder().decode(ControlReply.self, from: Data(line.utf8))
    }
}

/// The playlist a display plays (`state.displays[].playlist`).
public struct PlaylistState: Codable, Equatable, Sendable {
    public struct ItemFailure: Codable, Equatable, Sendable {
        /// The client's key of the item, unchanged.
        public var key: String
        public var code: String
        public var error: String

        public init(key: String, code: String, error: String) {
            self.key = key
            self.code = code
            self.error = error
        }
    }

    public var name: String
    public var count: Int
    /// The place of the current item in the list, from 0.
    public var index: Int
    /// The client's key of the item that shows; absent when none does (a round in which every
    /// item failed).
    public var key: String?
    public var order: String
    public var mode: String
    /// Mode `timer` only.
    public var interval: Int?
    /// Mode `daily` only.
    public var times: [String]?
    public var transition: String
    /// Transition `fade` only.
    public var transitionSeconds: Double?
    /// Seconds until the next change; absent in `manual`. It stands still while the wallpaper
    /// cannot be seen; 0 means the change happens when it is seen again.
    public var nextChangeSeconds: Double?
    /// The items of the last round that could not be shown.
    public var failures: [ItemFailure]
    /// Round 2 of 1.0.0 (capability `playlist-modes`): false while `next` and `previous` are
    /// refused with `no-playlist-step` (the mode `daytime`, a list of one item).
    public var canStep: Bool?
    public var changeOnVideoEnd: Bool?
    public var changeWhilePaused: Bool?
    public var beginFirst: Bool?
    public var intro: Bool?
    /// Mode `weekday` only: the day of the first item, 0 Monday to 6 Sunday.
    public var weekStart: Int?
    /// Mode `daytime` only: for each item the share of the day at which its part ends (the
    /// last one 1), with the markers the items carry and the rest laid out equally.
    public var dayEnds: [Double]?

    public init(name: String, count: Int, index: Int, key: String?, order: String, mode: String, interval: Int?,
                times: [String]?, transition: String, transitionSeconds: Double?, nextChangeSeconds: Double?,
                failures: [ItemFailure]) {
        self.name = name
        self.count = count
        self.index = index
        self.key = key
        self.order = order
        self.mode = mode
        self.interval = interval
        self.times = times
        self.transition = transition
        self.transitionSeconds = transitionSeconds
        self.nextChangeSeconds = nextChangeSeconds
        self.failures = failures
    }

    /// The status block of a playlist that plays.
    public init(runner: PlaylistRunner, at reading: PlaylistClockReading, timeZone: TimeZone = .current) {
        let spec = runner.spec
        self.init(name: spec.name, count: spec.items.count, index: runner.current, key: runner.showingKey,
                  order: spec.order.rawValue, mode: spec.mode.rawValue,
                  interval: spec.mode == .timer ? spec.interval : nil, times: spec.mode == .daily ? spec.times : nil,
                  transition: spec.transition.rawValue, transitionSeconds: spec.transition == .fade ? spec.transitionSeconds : nil,
                  nextChangeSeconds: runner.secondsUntilChange(at: reading, timeZone: timeZone).map { ($0 * 10).rounded() / 10 },
                  failures: runner.failures.map { ItemFailure(key: $0.key, code: $0.code, error: $0.error) })
        canStep = runner.canStep
        changeOnVideoEnd = spec.changeOnVideoEnd
        changeWhilePaused = spec.changeWhilePaused
        beginFirst = spec.beginFirst
        intro = spec.hasIntro
        weekStart = spec.mode == .weekday ? spec.weekStart : nil
        dayEnds = spec.mode == .daytime ? PlaylistSpec.dayEnds(of: spec.items).map { ($0 * 1_000_000).rounded() / 1_000_000 } : nil
    }
}

extension AgentState {
    /// The state with the blocks of round 3 of 1.0.0 filled in.
    public func withRoundThree(appRules: [AppRule], activeAppRule: ActiveAppRuleState?, hotkeys: [HotkeyState]?,
                               hotkeyRegistrar: String?, profiles: [ProfileSummary]?) -> AgentState {
        var state = self
        state.appRules = appRules
        state.activeAppRule = activeAppRule
        state.hotkeys = hotkeys
        state.hotkeyRegistrar = hotkeyRegistrar
        state.profiles = profiles
        return state
    }
}
