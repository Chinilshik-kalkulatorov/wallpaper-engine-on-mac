import Foundation
import Testing
@testable import DriftglassCore

/// An agent in memory: one display, the behaviour of the real one for the five requests.
final class FakeAgent: AgentTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var isRunning: Bool
    private var wallpaper: (source: String, title: String, muted: Bool)?
    /// The key of the playlist item the wallpaper was set from (`wallpaper.playlistKey`).
    private var shownKey: String?
    /// What the agent 0.2 keeps per wallpaper and resets with every `set`.
    private var overrides: [String: PropertyValue] = [:]
    private var allowNetwork = false
    private var userPaused = false
    private var requests: [String] = []
    /// Kinds this agent refuses, by the last path component of the item.
    var refused: [String: String] = [:]
    /// The stable code that goes with a refusal, by the same name.
    var refusedCodes: [String: String] = [:]
    /// What the agent says it can do; nil for an agent that does not say (0.2).
    var capabilities: [String]?
    /// The kind the agent reports for an item, by the last path component (default: video).
    var kinds: [String: String] = [:]
    /// What an item declares, by the same name. With an entry the agent lists the properties in
    /// its status and refuses values they do not take, as the real one does.
    var declared: [String: [PropertyDescription]] = [:]
    /// What a web wallpaper tried to reach, by the same name.
    var networks: [String: WebNetworkInfo] = [:]
    /// The scene block of an item, by the same name.
    var scenes: [String: SceneInfo] = [:]
    var restoreSkipped: String?
    var version = 1
    /// Property names this agent refuses a value for, whatever the value.
    var refusedValues: Set<String> = []
    /// This agent does not take a wallpaper off a display when asked.
    var refusesStop = false
    /// Requests this agent refuses whatever they hold, by request name, with the code of the refusal.
    var refusedRequests: [String: (error: String, code: String?)] = [:]

    // Increment 4. Everything below is used only when the capability is listed, as a real agent
    // that lacks it knows neither the request nor the field.
    /// What the renderer does with each option for an item, by the last path component (default: live).
    var optionSupport: [String: [OptionName: OptionSupport]] = [:]
    /// Option names this agent answers `invalid-property` for, whatever the value.
    var refusedOptions: Set<String> = []
    /// Increment 6: the agent knows the eight options of Wallpaper Engine (it reports them in
    /// `options` and `optionSupport` and takes them). Off: an agent of increment 4, which
    /// refuses their names.
    var increment6Options = false
    /// Increment 6: `state.audio` (with the capability `audio`) and `wallpaper.readsAudio`.
    var audio: AudioStatus?
    var readsAudio: [String: Bool] = [:]
    /// What `audio-permission` answers (its `permission` field).
    var permissionAnswer: String?
    /// Increment 7 (capability `layout`): the frame, pixels, UUID and marks of the display, the
    /// displays besides it (always reported, as several displays were before increment 7), and
    /// `state.layout`.
    var frame: DisplayFrame? = DisplayFrame(x: 0, y: 0, width: 1470, height: 956)
    var otherDisplays: [DisplayInfo] = []
    /// The review of increment 7: an agent that reports no display at all (a screen change not
    /// settled yet).
    var reportsNoDisplays = false
    var layout = "separate"
    /// Increment 7 (capability `screensaver`): `state.screensaver`.
    var screensaver = ScreensaverStatus(enabled: false, idleMinutes: 10, source: .current, respectMedia: true, active: false, idleSeconds: 0,
                                        startsIn: nil, blockedBy: "disabled")
    /// The option names this agent knows.
    var knownOptions: [OptionName] {
        increment6Options ? OptionName.legacy + OptionName.increment6 + (roundTwoOptions ? OptionName.roundTwo : []) : OptionName.legacy
    }
    /// Round 2 of increment 11: the agent takes `audio`, `position`, `panX`, `panY` and `zoom`.
    var roundTwoOptions = false
    /// `stop-playback` was asked for and `play` has not ended it.
    var stopped = false
    /// How many times `restore` was asked for.
    var restores = 0
    /// What `restore` shows again (a path), when the test gives one.
    var restorable: String?
    /// An agent of before increment 6 takes a rate of 0.25 to 4 only, as the real 0.5.0 does.
    func refusesRate(_ option: OptionName, _ value: PropertyValue) -> Bool {
        guard option == .rate, !increment6Options, case .number(let rate) = value else { return false }
        return !OptionValues.legacyRateRange.contains(rate)
    }
    private var options = OptionValues.defaults()
    /// The agent follows the contract's "Clarifications": it reports `wallpaper.optionsSet` and
    /// takes `null` in `set-options`.
    var clarified = false
    private var explicitOptions: Set<OptionName> = []
    private var engineRequest: String?
    /// The registry of scene engines (`state.sceneEngines`).
    var sceneEngines: [SceneEngineInfo] = []
    /// What the engines that were tried first reported, by item name.
    var tried: [String: [EngineAttempt]] = [:]
    /// The rules as the agent reports them.
    var rules = AgentRules(onBattery: "keep", lowPowerMode: "keep", fps: 30, sceneScale: 1, pauseWhenCovered: true)
    /// The playlist the display plays: the object of the request and the place of what shows.
    private var playlist: (object: [String: Any], index: Int)?
    /// The failures the status reports for the playlist.
    var playlistFailures: [PlaylistStatus.Failure] = []
    var nextChangeSeconds: Double? = 240
    /// Test hook: the playlist moves on to its next item just before the next request with this
    /// name is carried out (a change that falls due between two requests of the application).
    var playlistMovesOnBefore: String?
    /// Test hook: the reply to the next `status` is made at once, with the state of that moment,
    /// and handed back only when `releaseHeldStatus` is called: a status that arrives late.
    private var statusGate: DispatchSemaphore?
    private var heldGate: DispatchSemaphore?
    private var statusHeldNow = false
    /// Increment 11. Test hook: the next `set` is carried out at once and its reply handed back
    /// only when `releaseHeldSet` is called: a `set` that takes its time.
    private var setGate: DispatchSemaphore?
    private var heldSetGate: DispatchSemaphore?
    /// Increment 11 (capability `snapshot`): the one slot.
    private var snapshotSlot: (wallpaper: (source: String, title: String, muted: Bool)?, held: Bool) = (nil, false)
    /// Increment 11 (capability `steam-row`): `state.steamRow`.
    var steamRow: SteamRowStatus?
    // Round 3 of 1.0.0: what `set-app-rules`, `set-hotkeys` and `profile` were given, and what the
    // status reports for them.
    var appRuleObjects: [[String: Any]] = []
    var activeAppRule: ActiveAppRuleStatus?
    var hotkeyObjects: [[String: Any]] = []
    var agentProfiles: [ProfileStatus] = []
    /// The profile the last `profile load` carried.
    var loadedProfile: [String: Any]?
    /// The screensaver's sources of single displays (`screensaver-displays`).
    var screensaverDisplays: [String: ScreensaverStatus.Source] = [:]

    func holdNextSet() {
        lock.lock()
        setGate = DispatchSemaphore(value: 0)
        lock.unlock()
    }

    var setIsHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return heldSetGate != nil
    }

    func releaseHeldSet() {
        lock.lock()
        let gate = heldSetGate
        heldSetGate = nil
        lock.unlock()
        gate?.signal()
    }

    private func can(_ capability: String) -> Bool { capabilities?.contains(capability) ?? false }

    /// The object of the playlist the display plays, as the last `set-playlist` gave it.
    var playlistObject: [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return playlist?.object
    }

    func holdNextStatus() {
        lock.lock()
        statusGate = DispatchSemaphore(value: 0)
        lock.unlock()
    }

    /// True once the status that is held has been answered (its reply waits to be handed back).
    var statusIsHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return statusHeldNow
    }

    func releaseHeldStatus() {
        lock.lock()
        let gate = heldGate
        heldGate = nil
        statusHeldNow = false
        lock.unlock()
        gate?.signal()
    }

    /// What the agent's own menu-bar item does with «Звук»: the sound of the wallpaper that shows
    /// changes, and when a playlist shows it the choice is written into the playlist item.
    func menuSound(on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        setShownMuted(!on)
    }

    private func setShownMuted(_ muted: Bool) {
        guard var shown = wallpaper else { return }
        shown.muted = muted
        wallpaper = shown
        guard var playing = playlist, var items = playing.object["items"] as? [[String: Any]], playing.index < items.count else { return }
        items[playing.index]["muted"] = muted
        playing.object["items"] = items
        playlist = playing
    }

    /// Whether the wallpaper that shows is muted; nil when nothing shows.
    var shownMuted: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return wallpaper?.muted
    }

    /// Moves the playlist on by `step` items, as `next` and a change that falls due do.
    private func movePlaylist(by step: Int) -> (error: String, code: String?)? {
        guard let playing = playlist, let items = playing.object["items"] as? [[String: Any]], !items.isEmpty else {
            return ("the display plays no playlist", "no-wallpaper")
        }
        let index = (playing.index + step) % items.count
        if let refusal = show(items[index]) { return refusal }
        shownKey = items[index]["key"] as? String
        playlist = (playing.object, index)
        return nil
    }

    /// The options in force for what shows.
    var optionsInForce: OptionValues {
        lock.lock()
        defer { lock.unlock() }
        return options
    }

    /// Shows an item as `set` does; returns the refusal when the agent refuses it.
    private func show(_ object: [String: Any]) -> (error: String, code: String?)? {
        let path = object["path"] as? String ?? ""
        let name = URL(fileURLWithPath: path).lastPathComponent
        let values = (object["properties"] as? [String: Any] ?? [:]).compactMapValues { PropertyValue(json: $0) }
        if let reason = refused[name] { return (reason, refusedCodes[name]) }
        if let reason = refusal(of: values, item: name) { return (reason, "invalid-property") }
        var fresh = OptionValues.defaults(frameRate: rules.fps ?? 30)
        var named: Set<OptionName> = []
        if can("options") {
            // As the real agent does (OptionChanges.parse): an unknown name first, then the values.
            for key in (object["options"] as? [String: Any] ?? [:]).keys.sorted() {
                guard let option = OptionName(rawValue: key), knownOptions.contains(option) else { return ("unknown option \"\(key)\"", "bad-request") }
            }
            for (key, raw) in object["options"] as? [String: Any] ?? [:] {
                guard let option = OptionName(rawValue: key), knownOptions.contains(option) else { return ("unknown option \"\(key)\"", "bad-request") }
                guard let value = PropertyValue(json: raw), OptionValues.accepted(option, value) == value, !refusedOptions.contains(key),
                      !refusesRate(option, value) else {
                    return ("option \"\(key)\" does not take that value", "invalid-property")
                }
                fresh[option] = value
                named.insert(option)
            }
        }
        wallpaper = (path, name, object["muted"] as? Bool ?? true)
        userPaused = false
        overrides = values
        allowNetwork = object["allowNetwork"] as? Bool ?? false
        options = fresh
        explicitOptions = named
        engineRequest = can("scene-engines") ? (object["engine"] as? String ?? "auto") : nil
        return nil
    }

    /// The declared properties of what is showing, with the overrides in force.
    private func listed(_ name: String) -> [PropertyDescription] {
        (declared[name] ?? []).map { property in
            var shown = property
            if let override = overrides[property.name] {
                shown.value = override
                shown.source = "override"
            }
            return shown
        }
    }

    /// The first value the item does not take, in the agent's words; nil when all fit.
    private func refusal(of values: [String: PropertyValue], item name: String) -> String? {
        for (key, value) in values.sorted(by: { $0.key < $1.key }) where refusedValues.contains(key) {
            return "property \"\(key)\" does not take \(value.plainText)"
        }
        guard let properties = declared[name] else { return nil }
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            guard let property = properties.first(where: { $0.name == key }) else { return "the wallpaper has no property named \"\(key)\"" }
            if property.acceptedExactly(value) == nil { return "property \"\(key)\" does not take \(value.plainText)" }
        }
        return nil
    }

    init(running: Bool = true) {
        isRunning = running
    }

    var running: Bool {
        get { lock.lock(); defer { lock.unlock() }; return isRunning }
        set { lock.lock(); isRunning = newValue; lock.unlock() }
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    /// Request lines other than `status`.
    var actions: [String] { lines.filter { !$0.contains("\"status\"") } }

    func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply {
        lock.lock()
        var gate: DispatchSemaphore?
        if request.name == "status", let waiting = statusGate {
            gate = waiting
            statusGate = nil
        }
        var slowSet: DispatchSemaphore?
        if request.name == "set", let waiting = setGate {
            slowSet = waiting
            setGate = nil
        }
        let result = Result { try answer(request) }
        if let gate {
            heldGate = gate
            statusHeldNow = true
        }
        if let slowSet { heldSetGate = slowSet }
        lock.unlock()
        // The reply holds the state of this moment; it reaches the application when the test lets it.
        gate?.wait()
        slowSet?.wait()
        return try result.get()
    }

    /// Carries a request out and makes its reply. Called with the lock held.
    private func answer(_ request: AgentRequest) throws -> AgentReply {
        requests.append(request.line)
        guard isRunning else { throw AgentClientError.notRunning(socketPath: "/fake/agent.sock") }
        let object = (try? JSONSerialization.jsonObject(with: Data(request.line.utf8))) as? [String: Any] ?? [:]
        var failure: String?
        var code: String?
        if playlistMovesOnBefore == request.name {
            playlistMovesOnBefore = nil
            _ = movePlaylist(by: 1)
        }
        switch request.name {
        case _ where refusedRequests[request.name] != nil:
            (failure, code) = (refusedRequests[request.name]?.error, refusedRequests[request.name]?.code)
        case "set":
            if let refusal = show(object) {
                (failure, code) = (refusal.error, refusal.code)
            } else {
                // A single wallpaper ends the playlist of the display.
                playlist = nil
                shownKey = nil
            }
        case "set-options" where can("options"):
            if wallpaper == nil {
                (failure, code) = ("no wallpaper is showing", "no-wallpaper")
            } else {
                var changed = options
                var named = explicitOptions
                for (key, raw) in (object["options"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    guard let option = OptionName(rawValue: key), knownOptions.contains(option) else {
                        (failure, code) = ("unknown option \"\(key)\"", "bad-request")
                        break
                    }
                    if clarified, raw is NSNull {
                        changed[option] = OptionValues.defaults(frameRate: rules.fps ?? 30)[option]
                        named.remove(option)
                        continue
                    }
                    guard let value = PropertyValue(json: raw), OptionValues.accepted(option, value) == value, !refusedOptions.contains(key),
                          !refusesRate(option, value) else {
                        (failure, code) = ("option \"\(key)\" does not take that value", "invalid-property")
                        break
                    }
                    changed[option] = value
                    named.insert(option)
                }
                if failure == nil {
                    options = changed
                    explicitOptions = named
                }
            }
        case "set-playlist" where can("playlist"):
            let list = object["playlist"] as? [String: Any] ?? [:]
            let items = list["items"] as? [[String: Any]] ?? []
            let newModes = ["logon", "daytime", "weekday"].contains(list["mode"] as? String ?? "")
                || ["changeOnVideoEnd", "changeWhilePaused", "beginFirst", "intro"].contains { list[$0] != nil }
            if items.isEmpty || items.count > (can("playlist-modes") ? 1000 : 500) || (list["name"] as? String) == nil {
                (failure, code) = ("a playlist needs a name and 1 to 500 items", "bad-request")
            } else if newModes, !can("playlist-modes") {
                (failure, code) = ("field \"mode\" takes timer, daily, manual", "bad-request")
            } else if list["mode"] as? String == "weekday", items.count > 7 {
                (failure, code) = ("a playlist of the mode \"weekday\" has at most 7 items", "invalid-property")
            } else if Set(items.compactMap { $0["key"] as? String }).count != items.count {
                (failure, code) = ("every item of a playlist needs a key of its own", "bad-request")
            } else {
                // The item that is showing stays when its key is in the new list: it is not set
                // again and nothing of it is changed (contract, "Clarifications"); its new
                // settings are used the next time the playlist sets it.
                let current = playlist.flatMap { ($0.object["items"] as? [[String: Any]])?[$0.index]["key"] as? String }
                if list["start"] == nil, wallpaper != nil, let current, let place = items.firstIndex(where: { $0["key"] as? String == current }) {
                    playlist = (list, place)
                } else {
                    let start = min(max(list["start"] as? Int ?? 0, 0), items.count - 1)
                    if let refusal = show(items[start]) {
                        (failure, code) = (refusal.error, refusal.code)
                    } else {
                        shownKey = items[start]["key"] as? String
                        playlist = (list, start)
                    }
                }
            }
        case "next" where can("playlist"), "previous" where can("playlist"):
            let count = (playlist?.object["items"] as? [[String: Any]])?.count ?? 1
            if let refusal = movePlaylist(by: request.name == "next" ? 1 : count - 1) { (failure, code) = (refusal.error, refusal.code) }
        case "set-rules" where can("rules"):
            var changed = rules
            for (key, raw) in (object["rules"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                // Round 2: the rules of `playback-rules`, `other-audio` and `quality`.
                if let setting = EngineSetting(rawValue: key), setting.isRoundTwo {
                    guard let capability = setting.capability, can(capability) else {
                        (failure, code) = ("unknown rule \"\(key)\"", "bad-request")
                        break
                    }
                    guard let value = PropertyValue(json: raw), setting.accepted(value) == value else {
                        (failure, code) = ("rule \"\(key)\" does not take that value", "invalid-property")
                        break
                    }
                    changed.more[key] = value
                    continue
                }
                if key == "onBattery" || key == "lowPowerMode", raw as? String == "stop", can("playback-rules") {
                    if key == "onBattery" { changed.onBattery = "stop" } else { changed.lowPowerMode = "stop" }
                    continue
                }
                guard let name = AgentRules.Name(rawValue: key) else {
                    (failure, code) = ("unknown rule \"\(key)\"", "bad-request")
                    break
                }
                guard let value = PropertyValue(json: raw), AgentRules.accepted(name, value) == value else {
                    (failure, code) = ("rule \"\(key)\" does not take that value", "invalid-property")
                    break
                }
                switch (name, value) {
                case (.onBattery, .string(let text)): changed.onBattery = text
                case (.lowPowerMode, .string(let text)): changed.lowPowerMode = text
                case (.fps, .number(let number)): changed.fps = Int(number)
                case (.sceneScale, .number(let number)): changed.sceneScale = number
                case (.pauseWhenCovered, .bool(let flag)): changed.pauseWhenCovered = flag
                case (.clicks, .bool(let flag)) where can("clicks"): changed.clicks = flag
                case (.clicks, _):
                    // An agent without the capability does not know the rule.
                    (failure, code) = ("unknown rule \"\(key)\"", "bad-request")
                case (.audio, .string(let text)) where can("audio"): changed.audio = text
                case (.audio, _):
                    (failure, code) = ("unknown rule \"\(key)\"", "bad-request")
                default: break
                }
                if failure != nil { break }
            }
            if failure == nil { rules = changed }
        case "audio-permission" where can("audio"):
            break
        case "set-layout" where can("layout"):
            if let wanted = object["layout"] as? String, DisplayLayout(rawValue: wanted) != nil {
                layout = wanted
            } else {
                (failure, code) = ("\"set-layout\" needs \"layout\": separate, clone or span", "bad-request")
            }
        case "set-screensaver" where can("screensaver"):
            let changes = object["screensaver"] as? [String: Any] ?? [:]
            var next = screensaver
            for (key, raw) in changes.sorted(by: { $0.key < $1.key }) {
                switch key {
                case "enabled": next.enabled = raw as? Bool
                case "respectMedia": next.respectMedia = raw as? Bool
                case "idleMinutes":
                    guard let minutes = raw as? Int, ScreensaverStatus.minutesRange.contains(minutes) else {
                        (failure, code) = ("idleMinutes must be a whole number from 1 to 120", "bad-request")
                        break
                    }
                    next.idleMinutes = minutes
                case "displays" where can("screensaver-displays"):
                    for (uuid, value) in raw as? [String: Any] ?? [:] {
                        if value is NSNull {
                            screensaverDisplays[uuid] = nil
                        } else if value as? String == "current" {
                            screensaverDisplays[uuid] = .current
                        } else if let path = (value as? [String: Any])?["path"] as? String {
                            screensaverDisplays[uuid] = .item(path: path)
                        }
                    }
                case "source":
                    if raw as? String == "current" {
                        next.source = .current
                    } else if let path = (raw as? [String: Any])?["path"] as? String {
                        next.source = .item(path: path)
                    } else {
                        (failure, code) = ("source must be \"current\" or a wallpaper", "bad-request")
                    }
                default: (failure, code) = ("unknown screensaver setting \"\(key)\"", "bad-request")
                }
            }
            if failure == nil {
                next.blockedBy = next.enabled == true ? nil : "disabled"
                next.startsIn = next.enabled == true ? Double(next.idleMinutes ?? 10) * 60 - (next.idleSeconds ?? 0) : nil
                screensaver = next
            }
        case "screensaver" where can("screensaver"):
            if object["action"] as? String == "start" {
                screensaver.active = true
                screensaver.startsIn = nil
            } else {
                screensaver.active = false
            }
        case "snapshot" where can("snapshot"):
            switch object["action"] as? String {
            case "take": snapshotSlot = (wallpaper, true)
            case "restore":
                if snapshotSlot.held {
                    wallpaper = snapshotSlot.wallpaper
                    playlist = nil
                    shownKey = nil
                } else {
                    (failure, code) = ("no snapshot is held", "no-snapshot")
                }
            case "drop": snapshotSlot = (nil, false)
            default: (failure, code) = ("\"snapshot\" needs \"action\": take, restore or drop", "bad-request")
            }
        case "set-app-rules" where can("app-rules"):
            appRuleObjects = object["rules"] as? [[String: Any]] ?? []
        case "set-hotkeys" where can("hotkeys"):
            hotkeyObjects = object["hotkeys"] as? [[String: Any]] ?? []
        case "profile" where can("profiles"):
            if object["action"] as? String == "load" { loadedProfile = object["profile"] as? [String: Any] }
        case "reset-web-storage" where can("reset-web-storage"):
            break
        case "set-app-rules", "set-hotkeys", "profile", "reset-web-storage":
            (failure, code) = ("unknown request \"\(request.name)\"", "bad-request")
        case "stop-playback" where can("stop-play"):
            stopped = true
        case "play" where can("stop-play"):
            stopped = false
            userPaused = false
        case "restore" where can("stop-play"):
            restores += 1
            restoreSkipped = nil
            if let path = restorable { wallpaper = (path, URL(fileURLWithPath: path).lastPathComponent, true) }
        case "set-options", "set-playlist", "next", "previous", "set-rules", "audio-permission", "set-layout", "set-screensaver", "screensaver", "snapshot",
             "stop-playback", "play", "restore":
            // An agent without the capability does not know the request.
            (failure, code) = ("unknown request \"\(request.name)\"", "bad-request")
        case "set-properties":
            let values = (object["properties"] as? [String: Any] ?? [:]).compactMapValues { PropertyValue(json: $0) }
            if let shown = wallpaper {
                if let reason = refusal(of: values, item: shown.title) {
                    failure = reason
                    code = "invalid-property"
                } else {
                    for (name, value) in values { overrides[name] = value }
                }
            } else {
                failure = "no wallpaper is showing"
                code = "no-wallpaper"
            }
        case "mute":
            if wallpaper != nil {
                // As the real agent: also written into the playlist item that shows.
                setShownMuted(object["muted"] as? Bool ?? true)
            } else {
                failure = "no wallpaper is showing"
                code = "no-wallpaper"
            }
        case "pause": userPaused = true
        case "resume": userPaused = false
        case "stop":
            if refusesStop {
                failure = "the display is busy"
                code = "busy"
            } else {
                wallpaper = nil
                playlist = nil
                shownKey = nil
            }
        default: break
        }
        let shown = wallpaper.map { item -> WallpaperInfo in
            var info = WallpaperInfo(source: item.source, kind: kinds[item.title] ?? "video", title: item.title, muted: item.muted,
                                     videoWidth: 1920, videoHeight: 1080, frameRate: 30, codec: "avc1",
                                     allowNetwork: allowNetwork, propertyOverrides: overrides, properties: listed(item.title),
                                     network: networks[item.title].map { info in
                                         var info = info
                                         info.allowed = allowNetwork
                                         return info
                                     }, scene: scenes[item.title])
            if can("options") {
                info.options = options.keeping(knownOptions)
                var support: [OptionName: OptionSupport] = [:]
                for name in knownOptions { support[name] = optionSupport[item.title]?[name] ?? .live }
                info.optionSupport = support
                if clarified { info.optionsSet = explicitOptions }
            }
            if can("scene-engines") {
                info.engineRequest = engineRequest
                info.scene?.tried = tried[item.title] ?? []
            }
            if can("playlist"), playlist != nil { info.playlistKey = shownKey }
            if can("audio") { info.readsAudio = readsAudio[item.title] ?? false }
            if can("stop-play"), stopped { info.stopped = "user" }
            return info
        }
        var display = DisplayInfo(id: 1, name: "Built-in Retina Display", pointWidth: 1470, pointHeight: 956,
                                  playing: shown != nil && !userPaused && !stopped,
                                  pauseReasons: (userPaused ? ["user"] : []) + (stopped && can("stop-play") ? ["stopped"] : []),
                                  wallpaper: shown, error: nil)
        if can("playlist"), let playing = playlist {
            let items = playing.object["items"] as? [[String: Any]] ?? []
            let mode = playing.object["mode"] as? String
            display.playlist = PlaylistStatus(name: playing.object["name"] as? String ?? "", count: items.count, index: playing.index,
                                              key: items[playing.index]["key"] as? String, order: playing.object["order"] as? String, mode: mode,
                                              interval: playing.object["interval"] as? Int, times: playing.object["times"] as? [String] ?? [],
                                              transition: playing.object["transition"] as? String,
                                              nextChangeSeconds: mode == "manual" ? nil : nextChangeSeconds, failures: playlistFailures,
                                              canStep: can("playlist-modes") ? !(mode == "daytime" || mode == "weekday" || items.count < 2) : nil)
        }
        if can("layout") {
            display.uuid = "37D8832A-2D66-02CA-B9F7-8F30A301B230"
            display.frame = frame
            display.pixels = PixelSize(width: 2560, height: 1664)
            display.isMain = true
            display.isBuiltin = true
        }
        var state = AgentSnapshot(version: version, pid: 4242, footprintBytes: 20 << 20, uptimeSeconds: 5, displays: reportsNoDisplays ? [] : [display] + otherDisplays,
                                  capabilities: capabilities, restoreSkipped: restoreSkipped)
        if can("layout") { state.layout = layout }
        if can("screensaver") {
            state.screensaver = screensaver
            if can("screensaver-displays") { state.screensaver?.displays = screensaverDisplays }
        }
        // Round 3.
        if can("app-rules") {
            state.appRuleCount = appRuleObjects.count
            state.activeAppRule = activeAppRule
        }
        if can("hotkeys") {
            state.hotkeyRegistrar = "test"
            state.hotkeys = hotkeyObjects.map { object in
                HotkeyStatus(action: object["action"] as? String ?? "", keyCode: object["keyCode"] as? Int ?? 0,
                             modifiers: object["modifiers"] as? [String] ?? [], keys: "", title: object["title"] as? String,
                             display: (object["display"] as? Int).map(UInt32.init), registered: true)
            }
        }
        if can("profiles") { state.profiles = agentProfiles }
        if can("scene-engines") { state.sceneEngines = sceneEngines }
        if can("rules") {
            state.rules = rules
            // The rule of the finishing round is reported only by an agent that passes clicks on.
            state.rules?.clicks = can("clicks") ? (rules.clicks ?? true) : nil
            state.rules?.audio = can("audio") ? (rules.audio ?? "on") : nil
        }
        if can("audio") { state.audio = audio ?? AudioStatus(rule: rules.audio ?? "on") }
        if can("rules") {
            // Round 2: every rule of a capability the agent lists is reported, with its default.
            state.rules?.more = [:]
            for setting in EngineSetting.allCases where setting.isRoundTwo {
                if let capability = setting.capability, can(capability) { state.rules?.more[setting.rawValue] = rules.more[setting.rawValue] ?? setting.standard }
            }
        }
        if can("playback-rules") { state.windowAppOpen = true }
        if can("catalogue") { state.catalogue = CatalogueStatus(file: "missing") }
        if can("steam-row") { state.steamRow = steamRow }
        if can("snapshot"), snapshotSlot.held { state.heldSnapshot = HeldSnapshot(takenAt: 1, layout: layout, entries: snapshotSlot.wallpaper == nil ? 0 : 1) }
        let answer = request.name == "audio-permission" && failure == nil ? permissionAnswer : nil
        return AgentReply(ok: failure == nil, error: failure, state: state, code: code, permission: answer)
    }
}

/// launchd in memory, wired to the fake agent: loading the job starts it, unloading ends it.
final class FakeJobs: AgentJobControlling, @unchecked Sendable {
    let agentProgram = "/Applications/Driftglass.app/Contents/Helpers/driftglass-agent"
    let jobLabel = "local.driftglass.agent.dev-test"
    let jobLogPath = "/nonexistent/agent-launchd.log"
    private let lock = NSLock()
    private var job: LoadedJob?
    private var login = false
    private var log: [String] = []
    let agent: FakeAgent
    var ensureError: AgentJobError?
    /// The agent does not come up although the job loads.
    var agentStartsWithJob = true

    init(agent: FakeAgent) {
        self.agent = agent
    }

    var calls: [String] { lock.lock(); defer { lock.unlock() }; return log }

    func preload(program: String, running: Bool = true) {
        lock.lock()
        job = LoadedJob(path: "/x.plist", program: program, arguments: [program], state: running ? "running" : "not running", pid: running ? 1 : nil)
        lock.unlock()
    }

    var loginItemEnabled: Bool { lock.lock(); defer { lock.unlock() }; return login }

    func loaded() -> LoadedJob? { lock.lock(); defer { lock.unlock() }; return job }

    func pointsAtCurrentAgent(_ loaded: LoadedJob) -> Bool { loaded.arguments.first == agentProgram }

    func ensureRunning() throws -> AgentJobManager.Outcome {
        lock.lock()
        defer { lock.unlock() }
        log.append("ensureRunning")
        if let ensureError { throw ensureError }
        let previous = job
        var next = LoadedJob(path: "/x.plist", program: agentProgram, arguments: [agentProgram], state: "running", pid: 4242)
        // A job of this bundle that is loaded keeps the rule it was loaded with.
        if previous?.arguments.first == agentProgram { next.restartsOnFailure = previous?.restartsOnFailure ?? false }
        job = next
        if agentStartsWithJob { agent.running = true }
        guard let previous else { return .loaded }
        if previous.arguments.first != agentProgram { return .reloaded(previous: previous.arguments.first ?? "?") }
        return previous.isRunning ? .alreadyRunning : .restarted
    }

    func stop() throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        log.append("stop")
        guard job != nil else { return false }
        job = nil
        agent.running = false
        return true
    }

    func setLoginItem(_ enabled: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        log.append("setLoginItem \(enabled)")
        login = enabled
    }

    /// Where the "start at login" copy would be (never written by this fake).
    let loginFile = URL(fileURLWithPath: "/nonexistent/LaunchAgents/local.driftglass.agent.dev-test.plist")

    /// As the real manager, without files: the job goes and the agent with it.
    func removeJob() throws -> AgentJobManager.Removal {
        lock.lock()
        defer { lock.unlock() }
        log.append("removeJob")
        let wasLoaded = job != nil
        job = nil
        login = false
        agent.running = false
        return AgentJobManager.Removal(unloaded: wasLoaded)
    }

    /// As the real manager: a loaded job whose rule differs from what the agent says is loaded again.
    func reconcileRestartRule(agentRestartSafe: Bool) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        log.append("reconcileRestartRule \(agentRestartSafe)")
        guard var current = job, current.restartsOnFailure != agentRestartSafe else { return false }
        current.restartsOnFailure = agentRestartSafe
        job = current
        return true
    }
}

/// What the window would do with a copy or an open: recorded.
@MainActor
final class Recorder {
    var copied: [String] = []
    var opened: [URL] = []
}

@MainActor
struct ModelFixture {
    let sandbox: Sandbox
    let world: LibraryWorld
    let agent: FakeAgent
    let jobs: FakeJobs
    let model: AppModel
    let recorder = Recorder()

    /// With `items`, the library holds three wallpapers imported from folders named like Workshop
    /// ids, so that their keys (and the folders the agent is given) are 100, 200 and 300.
    init(agentRunning: Bool = true, items: Bool = true, web: WebStub? = nil, catalog: TestCatalogTransport? = nil) throws {
        sandbox = try Sandbox()
        world = LibraryWorld(sandbox: sandbox, web: web, catalog: catalog)
        if items {
            let ocean = try world.videoItem("sources/100", title: "Океан")
            let city = try world.sceneItem("sources/200", title: "Город")
            let stock = try world.videoItem("sources/300", title: "Stock")
            _ = world.service.importPaths([ocean.path, city.path, stock.path])
        }
        agent = FakeAgent(running: agentRunning)
        agent.refused = ["200": "wallpaper type \"scene\" is not supported by the agent yet (only \"video\" is)"]
        jobs = FakeJobs(agent: agent)
        model = AppModel(paths: sandbox.paths, transport: agent, jobs: jobs, library: world.service, pollInterval: 0.01, startTimeout: 0.3)
        // The tests of increments 2 to 10 were written for the default of their time: a wallpaper
        // without a saved choice is silent, and a `set` names no loudness. Rule 8 of increment 11
        // (it plays at volume 50) is the product's default and has its own tests, which put
        // `.wallpaperEngine` back (ReviewElevenTests.swift, SoundDefaultTests).
        model.soundDefault = .silent
        let recorder = self.recorder
        model.copyText = { text in
            recorder.copied.append(text)
            return true
        }
        model.openAddress = { address in
            recorder.opened.append(address)
            return true
        }
    }

    /// The folder of an item inside the library: what the agent is given in `set`.
    func folder(_ key: String) -> String {
        world.libraryRoot.appendingPathComponent("items/\(key)").path
    }

    func entry(_ key: String) -> LibraryEntry? { model.items.first { $0.id == key } }
}

@Suite @MainActor struct AppModelTests {
    @Test func startReadsTheLibraryAndTheAgentState() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        var changes = 0
        fixture.model.onChange = { changes += 1 }
        #expect(fixture.model.agent == .unknown)
        #expect(fixture.model.agentLine == Text.agentUnknown)
        #expect(!fixture.model.libraryLoaded)
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.libraryLoaded && fixture.model.libraryFailure == nil)
        #expect(fixture.model.items.map(\.title) == ["Город", "Океан", "Stock"])
        #expect(fixture.model.items.map(\.id) == ["200", "100", "300"])
        #expect(fixture.model.items.map(\.origin) == [.workshop, .workshop, .workshop])
        #expect(fixture.model.totalCount == 3 && fixture.model.presentCount == 3 && fixture.model.missingCount == 0)
        #expect(fixture.model.base == .missing)
        #expect(fixture.model.displays.count == 1)
        // The agent answers but launchd runs no job: it was started by hand, and the line says so.
        #expect(fixture.model.jobStatus == AppModel.JobStatus(loaded: false, running: false, current: false, program: nil))
        #expect(fixture.model.agentLine == Text.agentRunning(pid: 4242, megabytes: 20) + " · " + Text.agentOutsideLaunchd)
        #expect(changes > 0)
        #expect(fixture.jobs.calls.isEmpty)
        // The library lives below the application's folder, nowhere else.
        #expect(fixture.model.library.environment.libraryRoot.path == fixture.sandbox.paths.libraryRoot.path)
    }

    @Test func applyShowsTheItemOnAllDisplaysOrOneAndWritesTheHistory() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.perform(.apply(itemID: "100", display: nil)).value
        // The agent is given the folder inside the library.
        #expect(fixture.agent.actions == [AgentRequest.set(path: fixture.folder("100"), display: nil, muted: true).line])
        #expect(fixture.model.message == AppModel.Message(text: Text.doneApplied("Океан", Text.allDisplays), isError: false, serial: 2))
        #expect(fixture.model.displays.first?.wallpaper?.source == fixture.folder("100"))
        #expect(fixture.model.applyingItemID == nil && !fixture.model.isBusy)

        fixture.model.perform(.apply(itemID: "300", display: 1))
        await fixture.model.waitUntilIdle()
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder("300"), display: 1, muted: true).line)
        #expect(fixture.model.message?.text == Text.doneApplied("Stock", Text.displayNameWithSize("Built-in Retina Display", 1470, 956)))

        // Both are in the history: "recently used" shows the last one first.
        var filter = LibraryFilter()
        filter.sort = .recent
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.map(\.id).prefix(2) == ["300", "100"] || fixture.model.items.map(\.id).prefix(2) == ["100", "300"])
        #expect(fixture.model.items.last?.id == "200")
        // With that order shown, applying another one moves it to the front at once.
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        let history = try fixture.world.history()
        #expect(history.map(\.key).sorted() == ["100", "100", "300"])
        #expect(history.contains { $0.key == "300" && $0.display == "1" })
        #expect(history.first?.key == "100")
    }

    @Test func aKindTheAgentRefusesIsAnErrorInItsOwnWords() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.refused["300"] = "this agent plays nothing called Stock"
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        await fixture.model.execute(.apply(itemID: "300", display: nil))
        let message = try #require(fixture.model.message)
        #expect(message.isError)
        #expect(message.text == Text.agentSaid("this agent plays nothing called Stock"))
        // What played before still plays: no pretend success, and nothing new in the history.
        #expect(fixture.model.displays.first?.wallpaper?.title == "100")
        #expect(try fixture.world.history().map(\.key) == ["100"])
        await fixture.model.execute(.apply(itemID: "not-in-the-library", display: nil))
        #expect(fixture.model.message?.text == Text.itemGone)
    }

    /// A scene needs the Wallpaper Engine base files: when they are missing or only provisional,
    /// that is named as the reason next to the agent's own words.
    @Test func aSceneThatCannotPlayNamesTheBaseFiles() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.apply(itemID: "200", display: nil))
        let own = Text.agentSaid("wallpaper type \"scene\" is not supported by the agent yet (only \"video\" is)")
        // This agent sends no code: the missing base is added as a fact, not claimed as the reason.
        #expect(fixture.model.message == AppModel.Message(
            text: own + ". Кроме того, в библиотеке нет базовых файлов Wallpaper Engine, а сцены без них не воспроизводятся: «Файл → Получение обоев…», шаг 2.",
            isError: true, serial: 2))

        // The base arrives from Steam without a logged end: provisional.
        try fixture.world.steamBaseDepot()
        await fixture.model.execute(.steamImport)
        guard case .provisional = fixture.model.base else {
            Issue.record("the base should be provisional: \(fixture.model.base)")
            return
        }
        await fixture.model.execute(.apply(itemID: "200", display: nil))
        #expect(fixture.model.message?.text == own + ". " + (Text.sceneBaseReason(fixture.model.base) ?? ""))
        #expect(fixture.model.message?.text.contains("взяты предварительно") == true)

        // With the end logged the base is final and only the agent's words are left.
        try fixture.world.logDepotEnd()
        await fixture.model.execute(.steamImport)
        #expect(fixture.model.base == .present)
        await fixture.model.execute(.apply(itemID: "200", display: nil))
        #expect(fixture.model.message?.text == own)

        // The agent's code `assets-missing` is explained for any kind.
        fixture.agent.refused["100"] = "the Wallpaper Engine assets are missing"
        fixture.agent.refusedCodes["100"] = "assets-missing"
        try fixture.world.removeBase()
        await fixture.model.reloadLibrary(report: false)
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        // The agent itself says the base files are missing: the meaning of its code is the message,
        // its own words are the detail, and nothing is added about the base a second time.
        #expect(fixture.model.message?.text == "В библиотеке нет базовых файлов Wallpaper Engine, а сцены без них не воспроизводятся: «Файл → Получение обоев…», шаг 2. "
            + "Подробности: the Wallpaper Engine assets are missing")
        // A code that has nothing to do with the base files and a provisional base: nothing is added.
        #expect(Text.sceneBaseReason(.provisional("x"), code: "scene-host-missing") == nil)
        #expect(Text.sceneBaseReason(.provisional("x"), code: "scene-load-failed") != nil && Text.sceneBaseReason(.provisional("x"), code: nil) != nil)
    }

    @Test func aWallpaperThatIsNotDownloadedIsNotSentToTheAgent() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.want("777", title: "Желаемое")
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.missingCount == 1)
        await fixture.model.execute(.apply(itemID: "777", display: nil))
        #expect(fixture.model.message == AppModel.Message(text: Text.itemNotDownloaded("Желаемое", command: "workshop_download_item 431960 777"),
                                                          isError: true, serial: 1))
        #expect(fixture.agent.actions.isEmpty)
    }

    @Test func pauseResumeStopAndSound() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let ocean = fixture.folder("100")
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(fixture.model.message == AppModel.Message(text: Text.soundNeedsWallpaper, isError: true, serial: 1))

        await fixture.model.execute(.apply(itemID: "100", display: nil))
        await fixture.model.execute(.pause(display: 1))
        #expect(fixture.model.displays.first?.isPausedByUser == true)
        #expect(fixture.model.message?.text == Text.donePaused)
        await fixture.model.execute(.resume(display: nil))
        #expect(fixture.model.displays.first?.playing == true)

        // An agent without the capability `mute`: sound is part of `set`, the same item is set again.
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(fixture.agent.actions.last == AgentRequest.set(path: ocean, display: 1, muted: false).line)
        #expect(fixture.model.displays.first?.wallpaper?.muted == false)
        #expect(fixture.model.message?.text == Text.doneSoundOn)
        // The sound belongs to the wallpaper: another one starts silent, and this one comes back with its sound.
        #expect(try fixture.world.service.savedSettings(key: "100").soundOn == true)
        await fixture.model.execute(.apply(itemID: "300", display: 1))
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder("300"), display: 1, muted: true).line)
        await fixture.model.execute(.apply(itemID: "100", display: 1))
        #expect(fixture.agent.actions.last == AgentRequest.set(path: ocean, display: 1, muted: false).line)
        await fixture.model.execute(.sound(display: 1, on: false))
        #expect(fixture.model.displays.first?.wallpaper?.muted == true)
        #expect(try fixture.world.service.savedSettings(key: "100").soundOn == false)

        await fixture.model.execute(.stop(display: 1))
        #expect(fixture.model.displays.first?.wallpaper == nil)
        #expect(fixture.model.message?.text == Text.doneStopped)
        #expect(fixture.agent.actions.suffix(1) == [#"{"display":1,"request":"stop"}"#])
    }

    /// An agent that lists the capability changes the sound in place; playback does not start over.
    @Test func anAgentThatCanMuteIsAskedToMute() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.agent.capabilities = ["video", "web", "mute", "error-codes"]
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.snapshot?.can("mute") == true && fixture.model.snapshot?.can("scene") == false)
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(fixture.model.message?.text == Text.soundNeedsWallpaper)
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        let sets = fixture.agent.actions.count
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(fixture.agent.actions.last == #"{"display":1,"muted":false,"request":"mute"}"#)
        #expect(fixture.agent.actions.count == sets + 1)
        #expect(fixture.model.displays.first?.wallpaper?.muted == false && fixture.model.message?.text == Text.doneSoundOn)
        await fixture.model.execute(.sound(display: 1, on: false))
        #expect(fixture.agent.actions.last == AgentRequest.mute(display: 1, muted: true).line)
        #expect(fixture.model.displays.first?.wallpaper?.muted == true && fixture.model.message?.text == Text.doneSoundOff)
    }

    /// `set` resets the property values and the network permission, so the Sound switch must carry
    /// them, including values changed by another client after the last poll.
    @Test func soundKeepsThePropertyValuesAndTheNetworkPermission() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        let ocean = fixture.folder("100")
        // Shown the way `driftglassctl` would: network allowed, then one property changed.
        _ = try fixture.agent.send(try AgentRequest(name: "set", fields: ["path": ocean, "display": 1, "muted": true,
                                                                          "allowNetwork": true, "properties": ["speed": 2]]),
                                   timeout: 1)
        _ = try fixture.agent.send(try AgentRequest(name: "set-properties", fields: ["display": 1, "properties": ["speed": 4, "showgrid": false]]),
                                   timeout: 1)
        await fixture.model.execute(.sound(display: 1, on: true))
        #expect(fixture.model.message?.text == Text.doneSoundOn)
        let line = try #require(fixture.agent.actions.last)
        let sent = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(sent["request"] as? String == "set" && sent["path"] as? String == ocean && sent["display"] as? Int == 1)
        #expect(sent["muted"] as? Bool == false)
        #expect(sent["allowNetwork"] as? Bool == true)
        let properties = try #require(sent["properties"] as? [String: Any])
        #expect(properties["speed"] as? Double == 4 && properties["showgrid"] as? Bool == false && properties.count == 2)
        let shown = try #require(fixture.model.displays.first?.wallpaper)
        #expect(shown.muted == false && shown.allowNetwork == true)
        #expect(shown.propertyOverrides == ["speed": .number(4), "showgrid": .bool(false)])

        // Without overrides and without network the request is the plain `set` of before.
        await fixture.model.execute(.apply(itemID: "300", display: 1))
        await fixture.model.execute(.sound(display: 1, on: false))
        #expect(fixture.agent.actions.last == AgentRequest.set(path: fixture.folder("300"), display: 1, muted: true).line)
    }

    @Test func withoutAnAgentEveryActionSaysSo() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.agent == .notRunning)
        #expect(fixture.model.agentLine == Text.agentNotRunning)
        #expect(fixture.model.displays.isEmpty)
        await fixture.model.execute(.apply(itemID: "100", display: nil))
        #expect(fixture.model.message == AppModel.Message(text: Text.agentNotRunningError, isError: true, serial: 2))
        await fixture.model.execute(.pause(display: nil))
        #expect(fixture.model.message?.isError == true)
        // The library needs no agent.
        #expect(fixture.model.items.count == 3)
    }

    @Test func startAndStopAgentGoThroughLaunchd() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.startAgent)
        // This agent does not say that it is safe to restart: the job gets no restart rule.
        #expect(fixture.jobs.calls == ["ensureRunning", "reconcileRestartRule false"])
        #expect(fixture.model.snapshot?.pid == 4242)
        #expect(fixture.model.jobStatus == AppModel.JobStatus(loaded: true, running: true, current: true, program: fixture.jobs.agentProgram))
        #expect(fixture.model.message?.text == Text.agentStarted)
        #expect(fixture.model.agentLine == Text.agentRunning(pid: 4242, megabytes: 20))

        await fixture.model.execute(.startAgent)
        #expect(fixture.model.message?.text == Text.agentAlreadyRunning)

        await fixture.model.execute(.stopAgent)
        #expect(fixture.model.agent == .notRunning)
        #expect(fixture.model.jobStatus?.loaded == false)
        #expect(fixture.model.message?.text == Text.agentStopped)
        await fixture.model.execute(.stopAgent)
        #expect(fixture.model.message?.text == Text.agentWasNotRunning)
    }

    @Test func atLaunchAJobOfAnotherBundleIsReplacedAndSaid() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        fixture.jobs.preload(program: "/old/Driftglass.app/Contents/Helpers/driftglass-agent")
        await fixture.model.start(startAgent: true)
        #expect(fixture.model.message?.text == Text.agentReloaded("/old/Driftglass.app/Contents/Helpers/driftglass-agent"))
        #expect(fixture.model.jobStatus?.current == true)
        #expect(fixture.model.snapshot != nil)
    }

    @Test func atLaunchARunningJobOfThisBundleIsLeftAloneQuietly() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        fixture.jobs.preload(program: fixture.jobs.agentProgram)
        await fixture.model.start(startAgent: true)
        #expect(fixture.model.message == nil)
        #expect(fixture.model.snapshot != nil)
    }

    @Test func anAgentStartedByHandIsNeitherDoubledNorStopped() async throws {
        let fixture = try ModelFixture(agentRunning: true)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: true)
        #expect(fixture.jobs.calls.isEmpty)
        #expect(fixture.model.message?.text == Text.agentRunsOutsideLaunchd(4242))
        await fixture.model.execute(.stopAgent)
        #expect(fixture.model.message == AppModel.Message(text: Text.agentOutsideLaunchdCannotStop(4242), isError: true, serial: 2))
        #expect(fixture.model.snapshot != nil)
    }

    @Test func aJobThatLoadsButAnAgentThatNeverAnswersIsAnError() async throws {
        let fixture = try ModelFixture(agentRunning: false)
        defer { fixture.sandbox.remove() }
        fixture.jobs.agentStartsWithJob = false
        await fixture.model.execute(.startAgent)
        #expect(fixture.model.message == AppModel.Message(text: Text.agentDidNotAnswer(fixture.jobs.jobLogPath, nil), isError: true, serial: 1))
        #expect(fixture.model.agent == .notRunning)

        fixture.jobs.ensureError = .agentMissing(fixture.jobs.agentProgram)
        await fixture.model.execute(.startAgent)
        #expect(fixture.model.message?.text == Text.agentExecutableMissing(fixture.jobs.agentProgram))
    }

    @Test func loginSwitch() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        #expect(!fixture.model.loginItemEnabled)
        await fixture.model.execute(.setLoginItem(true))
        #expect(fixture.model.loginItemEnabled && fixture.model.message?.text == Text.loginItemOn)
        await fixture.model.execute(.setLoginItem(false))
        #expect(!fixture.model.loginItemEnabled
            && fixture.model.message?.text == Text.loginItemOff(LaunchFactsCollector.mask(fixture.sandbox.paths.loginAgentsDirectory.path, identity: .current)))
        #expect(fixture.jobs.calls == ["setLoginItem true", "setLoginItem false"])
    }

    @Test func addingImportsIntoTheLibraryAndRemovingDeletesOurCopy() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(fixture.model.items.isEmpty && fixture.model.totalCount == 0)
        let clip = try fixture.sandbox.file("clips/Закат.mp4", "video bytes")
        let item = try fixture.world.videoItem("clips/4242", title: "Из Мастерской")
        let text = try fixture.sandbox.file("readme.txt")
        var progress: [AppModel.ProgressInfo] = []
        fixture.model.onChange = { if let shown = fixture.model.progress { progress.append(shown) } }

        await fixture.model.execute(.addPaths([fixture.sandbox.root.appendingPathComponent("clips").path, text.path]))
        // The good ones are in; the refusal is said with the reason, in red.
        #expect(fixture.model.items.map(\.title) == ["Закат", "Из Мастерской"])
        let message = try #require(fixture.model.message)
        #expect(message.isError)
        #expect(message.text == Text.importedItems(["Из Мастерской", "Закат"]) + " " + Text.importFailedLine(text.path, Text.failure(.notAWallpaper))
            || message.text == Text.importedItems(["Закат", "Из Мастерской"]) + " " + Text.importFailedLine(text.path, Text.failure(.notAWallpaper)))
        #expect(!progress.isEmpty && fixture.model.progress == nil && !fixture.model.importRunning && !fixture.model.isBusy)
        #expect(FileManager.default.fileExists(atPath: clip.path) && FileManager.default.fileExists(atPath: item.path))

        // Showing on the display, then removed: taken off the display first, our copy deleted,
        // the source untouched; the Workshop item stays as a wallpaper that is not downloaded.
        await fixture.model.execute(.apply(itemID: "4242", display: nil))
        let local = try #require(fixture.model.items.first { $0.title == "Закат" })
        let plan = fixture.model.removalPlan(for: [local.id, "4242", "no-such-key"])
        #expect(plan.copies.map(\.id) == [local.id, "4242"] && plan.records.isEmpty && plan.needsConfirmation && plan.copyBytes > 0)
        await fixture.model.execute(.removeItems(plan.keys))
        #expect(fixture.agent.actions.last == #"{"display":1,"request":"stop"}"#)
        #expect(fixture.model.displays.first?.wallpaper == nil)
        #expect(fixture.model.items.map(\.id) == ["4242"] && fixture.entry("4242")?.isPresent == false)
        #expect(fixture.model.message?.isError == false)
        #expect(fixture.model.message?.text.contains(Text.removedWasShowing) == true)
        #expect(FileManager.default.fileExists(atPath: clip.path) && FileManager.default.fileExists(atPath: item.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.folder("4242")))

        // What is left is a record without files: it goes without a question.
        let record = fixture.model.removalPlan(for: ["4242"])
        #expect(record.records.map(\.id) == ["4242"] && !record.needsConfirmation)
        await fixture.model.execute(.removeItems(["4242"]))
        #expect(fixture.model.items.isEmpty && fixture.model.message?.text == Text.removedRecords(1))
        await fixture.model.execute(.removeItems(["4242"]))
        #expect(fixture.model.message == AppModel.Message(text: Text.itemGone, isError: true, serial: fixture.model.message?.serial ?? 0))
    }

    @Test func favouritesAndCollections() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.setFavourite(keys: ["100", "200"], true))
        #expect(fixture.model.message?.text == Text.favouriteAdded(2, asked: 2))
        #expect(fixture.model.items.filter(\.isFavourite).map(\.id) == ["200", "100"])
        await fixture.model.execute(.setFavourite(keys: ["100", "300"], true))
        #expect(fixture.model.message?.text == Text.favouriteAdded(1, asked: 2))
        await fixture.model.execute(.setFavourite(keys: ["300"], false))
        #expect(fixture.model.message?.text == Text.favouriteRemoved(1, asked: 1))

        await fixture.model.execute(.createCollection("Вечер", adding: ["100", "200"]))
        #expect(fixture.model.message?.text == Text.collectionCreated("Вечер", added: 2))
        #expect(fixture.model.collections == [CollectionInfo(name: "Вечер", keys: ["100", "200"])])
        #expect(fixture.model.collectionsHoldingAll(["100"]) == ["Вечер"] && fixture.model.collectionsHoldingAll(["100", "300"]).isEmpty)
        await fixture.model.execute(.createCollection("Вечер", adding: []))
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text.hasPrefix("Коллекция не изменена:") == true)

        // The filter follows the collection it shows when that is renamed, and lets go when it is deleted.
        var filter = LibraryFilter()
        filter.collection = "Вечер"
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.map(\.id) == ["200", "100"])
        await fixture.model.execute(.renameCollection("Вечер", to: "Ночь"))
        #expect(fixture.model.filter.collection == "Ночь" && fixture.model.items.count == 2)
        await fixture.model.execute(.removeFromCollection("Ночь", keys: ["200"]))
        #expect(fixture.model.items.map(\.id) == ["100"] && fixture.model.message?.text == Text.collectionRemoved("Ночь", removed: 1))
        await fixture.model.execute(.addToCollection("Ночь", keys: ["100", "300"]))
        #expect(fixture.model.message?.text == Text.collectionAdded("Ночь", added: 1, asked: 2))
        await fixture.model.execute(.deleteCollection("Ночь"))
        #expect(fixture.model.collections.isEmpty && fixture.model.filter.collection == nil && fixture.model.items.count == 3)
        #expect(fixture.model.message?.text == Text.collectionDeleted("Ночь"))
    }

    @Test func theGridFollowsTheLastFilterWhateverOrderTheReadingsEndIn() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        // Typed quickly: three filters, three readings under way; only the last one may be shown.
        for text in ["о", "ок", "океан"] {
            var filter = LibraryFilter()
            filter.text = text
            fixture.model.setFilter(filter)
        }
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.filter.text == "океан" && fixture.model.items.map(\.id) == ["100"])
        var filter = LibraryFilter()
        filter.kind = .scene
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.map(\.id) == ["200"] && fixture.model.totalCount == 3)
        filter = LibraryFilter()
        filter.text = "такого нет"
        fixture.model.setFilter(filter)
        await fixture.model.waitUntilIdle()
        #expect(fixture.model.items.isEmpty && fixture.model.presentCount == 3)
    }

    /// Opening the console is the only thing ever asked of Steam, and only by its own action.
    @Test func steamIsAskedForNothingButItsConsoleOnRequest() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        try fixture.world.steamItem("9001", title: "Закат")
        await fixture.model.start(startAgent: false)
        for action in [AppModel.Action.steamWatch, .steamWatch, .steamImport, .reloadLibrary, .copyBaseCommand, .refreshMetadata,
                       .steamImportItems(["9001"]), .copyItemCommands(["9001"]), .copyPlanCommands(limit: 5)] {
            await fixture.model.execute(action)
        }
        #expect(fixture.recorder.opened.isEmpty)
        await fixture.model.execute(.openSteamConsole)
        #expect(fixture.recorder.opened.map(\.absoluteString) == ["steam://open/console"])
        #expect(fixture.model.message == AppModel.Message(text: Text.steamConsoleOpened, isError: false, serial: fixture.model.message?.serial ?? 0))
        // Without a window to open it, that is an error and not a pretend success.
        fixture.model.openAddress = nil
        await fixture.model.execute(.openSteamConsole)
        #expect(fixture.model.message?.text == Text.steamConsoleNotOpened && fixture.model.message?.isError == true)
        fixture.model.copyText = nil
        await fixture.model.execute(.copyBaseCommand)
        #expect(fixture.model.message?.text == Text.copyFailed && fixture.model.message?.isError == true)
    }

    @Test func theRegularLookImportsQuietlyAndSaysWhatItTook() async throws {
        let fixture = try ModelFixture(items: false)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        #expect(!fixture.model.steamChecked && Text.steamStatusLine(fixture.model.steam, checked: fixture.model.steamChecked) == Text.steamChecking)
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.steamChecked && !fixture.model.steam.steamFound && fixture.model.message == nil)

        try fixture.world.steamItem("9001", title: "Закат")
        try fixture.world.steamItem("9004", title: "Ещё пишется", agedSeconds: 0)
        await fixture.model.execute(.steamWatch)
        // Seen, counted, nothing said and nothing taken yet.
        #expect(fixture.model.steam.readyItems == 1 && fixture.model.steam.arriving.count == 1 && fixture.model.message == nil && fixture.model.items.isEmpty)
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.items.map(\.id) == ["9001"] && fixture.entry("9001")?.isPresent == true)
        #expect(fixture.model.message == AppModel.Message(text: Text.steamTookItems(["Закат"]), isError: false, serial: 1))
        #expect(fixture.model.lastSteamNote == Text.steamTookItems(["Закат"]))
        #expect(fixture.model.steam.waitingCount == 0)
        // Nothing new: nothing said.
        await fixture.model.execute(.steamWatch)
        #expect(fixture.model.message?.serial == 1)
        // The button always answers.
        await fixture.model.execute(.steamImport)
        #expect(fixture.model.message?.text == Text.steamNothingNew + " " + Text.steamArrivingCount(1))
        await fixture.model.execute(.steamImportItems(["555"]))
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text == Text.steamHasNotDownloaded(["555"]))
    }

    @Test func wantedListsCommandsAndMetadataWithProgress() async throws {
        let box = LibraryServiceWantedTests.HostBox()
        let web = WebStub(handler: LibraryServiceWantedTests.catalogue { box.host })
        box.host = web.host
        let fixture = try ModelFixture(items: false, web: web)
        defer { fixture.sandbox.remove() }
        await fixture.model.start(startAgent: false)
        await fixture.model.execute(.copyPlanCommands(limit: 5))
        #expect(fixture.model.message?.text == Text.noCommandsFit(WantedSummary()) && fixture.model.message?.isError == true)
        await fixture.model.execute(.importCollection("   "))
        #expect(fixture.model.message?.text == Text.failure(.notWorkshopAddress))

        var progress: [AppModel.ProgressInfo] = []
        fixture.model.onChange = { if let shown = fixture.model.progress, progress.last != shown { progress.append(shown) } }
        await fixture.model.execute(.importCollection("900"))
        // The list is in, and titles, sizes and pictures followed by themselves, with the progress shown.
        #expect(fixture.model.wanted.lists.map(\.name) == ["collection-900"])
        #expect(fixture.model.items.map(\.title) == ["Закат", Text.untitledWorkshopItem("9003"), "Туманный лес"])
        #expect(fixture.entry("9002")?.previewPath?.hasSuffix("/library/cache/previews/9002.png") == true)
        #expect(fixture.entry("9003")?.notPublic == true)
        let message = try #require(fixture.model.message)
        #expect(!message.isError)
        #expect(message.text == Text.wantedImported(list: "коллекция 900", total: 3, added: 3, present: 0) + " "
            + Text.metadataDone(asked: 3, answered: 3, notPublic: 1, unanswered: 0) + " " + Text.previewsDone(fetched: 2, failed: 0, wanted: 2))
        #expect(progress.contains { $0.total == 3 && $0.text.hasPrefix("Сведения из Мастерской: ") })
        #expect(progress.contains { $0.total == 2 && $0.text.hasPrefix("Картинки из Мастерской: ") })
        #expect(fixture.model.progress == nil && !fixture.model.metadataRunning)

        // Chosen tiles: one line each; a tile that is no Workshop download is left out and said.
        await fixture.model.execute(.copyItemCommands(["9002", "9001", "nothing"]))
        #expect(fixture.recorder.copied.last == "workshop_download_item 431960 9002\nworkshop_download_item 431960 9001\n")
        #expect(fixture.model.message?.text == Text.copiedItemCommands(2, skipped: 0))
        await fixture.model.execute(.copyBaseCommand)
        #expect(fixture.recorder.copied.last == "download_depot 431960 431961\n")
        // The plan: the scene first, then the video.
        await fixture.model.execute(.copyPlanCommands(limit: 5))
        #expect(fixture.recorder.copied.last == "workshop_download_item 431960 9002\nworkshop_download_item 431960 9001\n")
        #expect(fixture.model.message?.text == Text.copiedPlanCommands(2, bytes: 5 << 20))
        // Nothing fits: said with the numbers, nothing copied.
        fixture.world.space.free = (5 << 30) + 100
        let copies = fixture.recorder.copied.count
        await fixture.model.execute(.copyPlanCommands(limit: 5))
        #expect(fixture.recorder.copied.count == copies && fixture.model.message?.isError == true)
        #expect(fixture.model.message?.text == Text.noCommandsFit(fixture.model.wanted) && fixture.model.message?.text.contains("свободно 5,00 ГБ") == true)
        fixture.world.space.free = 100 << 30

        let saved = fixture.sandbox.root.appendingPathComponent("commands.txt")
        await fixture.model.execute(.saveCommands(path: saved.path))
        #expect(try String(contentsOf: saved, encoding: .utf8) == "workshop_download_item 431960 9002\nworkshop_download_item 431960 9001\n")
        #expect(fixture.model.message?.text == Text.commandsSaved(saved.path, count: 2, notPublic: 0))

        // Offline: a clear message in red; the list and the tiles stay.
        _ = try fixture.world.service.importWantedFiles([try fixture.sandbox.file("ids.txt", "9005\n").path])
        web.offline = true
        await fixture.model.execute(.refreshMetadata)
        #expect(fixture.model.message?.isError == true && fixture.model.message?.text.hasPrefix("Нет связи с Мастерской Steam") == true)
        #expect(fixture.entry("9005") != nil && fixture.model.wanted.needingMetadata == 1)

        await fixture.model.execute(.deleteWantedList("collection-900"))
        #expect(fixture.model.wanted.lists.map(\.name) == ["manual"] && fixture.model.items.map(\.id) == ["9005"])
        #expect(fixture.model.message?.text == Text.wantedListDeleted("collection-900", droppedTiles: 3))
    }

    @Test func aLibraryThatCannotBeOpenedIsSaidAndNothingIsShown() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        // A plain file where the library folder should be.
        try sandbox.file("library", "not a folder")
        let agent = FakeAgent()
        let world = LibraryWorld(sandbox: sandbox)
        let model = AppModel(paths: sandbox.paths, transport: agent, jobs: FakeJobs(agent: agent), library: world.service, pollInterval: 0.01, startTimeout: 0.3)
        model.soundDefault = .silent
        await model.start(startAgent: false)
        #expect(model.libraryLoaded && model.items.isEmpty)
        #expect(model.libraryFailure?.hasPrefix("Библиотека не открылась:") == true)
        await model.execute(.reloadLibrary)
        #expect(model.message?.isError == true && model.message?.text == model.libraryFailure)
        await model.execute(.addPaths([try sandbox.file("clip.mp4").path]))
        #expect(model.message?.isError == true)
    }

    @Test func refreshFollowsAnAgentThatGoesAndComesBack() async throws {
        let fixture = try ModelFixture()
        defer { fixture.sandbox.remove() }
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.snapshot != nil)
        fixture.agent.running = false
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.agent == .notRunning)
        fixture.agent.running = true
        await fixture.model.refresh(includeJob: false)
        #expect(fixture.model.snapshot?.displays.count == 1)
        // A poll never replaces what the last action said.
        #expect(fixture.model.message == nil)
    }
}

@Suite struct DisplayPresentationTests {
    func display(wallpaper: WallpaperInfo? = nil, playing: Bool = false, reasons: [String] = [], error: String? = nil) -> DisplayInfo {
        DisplayInfo(id: 69_734_272, name: "Built-in Retina Display", pointWidth: 1470, pointHeight: 956, playing: playing,
                    pauseReasons: reasons, wallpaper: wallpaper, error: error)
    }

    let clip = WallpaperInfo(source: "/a", kind: "video", title: "Ocean\u{202E}", muted: true, videoWidth: nil, videoHeight: nil,
                             frameRate: nil, codec: nil)

    @Test func nameAndWallpaper() {
        #expect(DisplayPresentation.name(display()) == "Built-in Retina Display (1470×956)")
        var unnamed = display()
        unnamed.name = ""
        unnamed.pointWidth = nil
        #expect(DisplayPresentation.name(unnamed) == Text.displayNumber(69_734_272))
        #expect(DisplayPresentation.wallpaperLine(display()) == Text.noWallpaper)
        #expect(DisplayPresentation.wallpaperLine(display(wallpaper: clip)) == "Ocean — видео")
        var future = clip
        future.kind = "hologram"
        future.title = ""
        #expect(DisplayPresentation.wallpaperLine(display(wallpaper: future)) == "\(Text.untitled) — hologram")
    }

    @Test func playingOrPausedAndWhy() {
        #expect(DisplayPresentation.stateLine(display()) == Text.stateNothing)
        #expect(DisplayPresentation.stateLine(display(wallpaper: clip, playing: true)) == "воспроизводится · без звука")
        #expect(DisplayPresentation.stateLine(display(wallpaper: clip, reasons: ["user", "occluded"]))
            == "на паузе: по вашей команде, \(Text.pauseReason("occluded")) · без звука")
        #expect(DisplayPresentation.stateLine(display(wallpaper: clip, reasons: ["thermal"])) == "на паузе: thermal · без звука")
        var loud = clip
        loud.muted = false
        #expect(DisplayPresentation.stateLine(display(wallpaper: loud, playing: false, error: "decoder\nfailed"))
            == "не воспроизводится · звук включён · ошибка: decoder failed")
        #expect(Text.pauseReason("locked") == "экран заблокирован")
    }
}
