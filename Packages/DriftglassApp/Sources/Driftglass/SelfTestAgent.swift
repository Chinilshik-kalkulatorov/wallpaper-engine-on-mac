import DriftglassCore
import Foundation

/// The transport of a self-test run. It carries every request to the real agent on its socket,
/// except while the stand-in is switched on: then the requests are answered in memory by an agent
/// that follows the text of the increment 4 contract (docs/02-architecture.md: options, scene
/// engines, playlists, rules; and of its finishing round: the rule `clicks` behind the capability
/// of that name, `wallpaper.playlistKey`, the sound of a playlist item; and of increment 6: the
/// eight options of Wallpaper Engine, the rule `audio`, `state.audio`, `wallpaper.readsAudio` and
/// the request `audio-permission`, all behind the capability `audio`; and of increment 7: the
/// arrangement of the displays and `set-layout` behind the capability `layout`, its own
/// screensaver behind `screensaver`) and nothing else. Its sound is invented: no audio device,
/// tap or permission of the system is involved; its displays are invented too (one, or the
/// arrangement a step sets), and its screensaver is a state, never a window.
///
/// Why it exists: the window is written against that contract while the agent side is being
/// written against the same text. The stand-in lets the self-test press the real controls of the
/// window and see the requests they send and how the window draws the replies, whatever the
/// bundled agent can do already. Its replies are JSON lines read by the same parser as a real
/// reply. Every step that uses it says so in its name ("contract stand-in"); it proves the window,
/// never the agent, and no step against the bundled agent ever sees it.
final class SelfTestAgent: AgentTransport, @unchecked Sendable {
    private let real: SocketAgentClient
    private let lock = NSLock()
    private var standIn = false
    private var received: [String] = []
    /// The request lines that went to the real agent through this transport, without the status
    /// requests: what the application itself sent it.
    private var forwarded: [String] = []
    /// Capabilities the stand-in leaves out of its list, to show the window an agent without them.
    private var withheld: Set<String> = SelfTestAgent.roundOneCapabilities.union(SelfTestAgent.roundTwoCapabilities).union(SelfTestAgent.roundThreeCapabilities)
        .union(SelfTestAgent.oneOneZeroCapabilities)
    /// Increment 11: the one slot of `snapshot`, and `state.steamRow`.
    private var snapshotSlot: (held: Bool, wallpaper: [String: Any]?, options: [String: Any], named: Set<String>, engine: String) = (false, nil, [:], [], "auto")
    private var steamRow: [String: Any]?
    /// Rules that stay in the status although their capability is withheld.
    private var reportedAnyway: Set<String> = []

    // The state of the stand-in: one display.
    private var wallpaper: [String: Any]?
    private var options: [String: Any] = [:]
    /// The names set explicitly (`wallpaper.optionsSet`, contract "Clarifications").
    private var optionsSet: Set<String> = []
    private var engineRequest = "auto"
    private var userPaused = false
    private var playlist: [String: Any]?
    private var playlistIndex = 0
    private var failures: [[String: Any]] = []
    private var rules: [String: Any] = SelfTestAgent.defaultRules.merging(SelfTestAgent.roundTwoRules) { first, _ in first }
    private var started = Date()
    /// Folder names of scenes that load and draw one flat colour with every engine (the
    /// increment 5 contract: `renderer.scene.picture` is `blank`).
    private var blankScenes: Set<String> = []
    /// True: a wallpaper that shows reports the properties its `project.json` declares, with the
    /// labels as they are written there, like the agent does. False (the default, as before
    /// increment 5): an empty list.
    private var reportsProperties = false
    /// Increment 6: `state.audio` as the stand-in reports it (a JSON object), and the folder names
    /// of wallpapers that read the sound.
    private var audio: [String: Any] = SelfTestAgent.defaultAudio
    private var audioReaders: Set<String> = []
    /// What `audio-permission` answers.
    private var permissionAnswer = "denied"

    // Increment 7. The displays: the first is the stand-in's display of before (`displayID`,
    // whose state is the one above); the others each keep a wallpaper and a playlist of their own.
    private var arrangement: [StandInDisplay] = SelfTestAgent.oneDisplay
    private var extras: [Int: Prepared] = [:]
    private var extraPlaylists: [Int: (list: [String: Any], index: Int)] = [:]
    private var layout = "separate"
    /// The screensaver: its settings as the agent keeps them, and what the steps make of the
    /// world (input, a video, a lock).
    private var screensaver: [String: Any] = SelfTestAgent.defaultScreensaver
    private var screensaverActive = false
    private var idleSeconds = 0.0
    private var mediaPlaying = false
    private var forcedBlock: String?
    /// The programs a video plays in (`mediaHeldBy`), the power rule that holds the wallpapers
    /// (`battery`, `low-power`), and an end that was not input (`waitsForInput`), as the agent of
    /// increment 7 reports them.
    private var mediaHolders: [String] = []
    private var powerHolds: [String] = []
    private var waitingForInput = false

    static let displayID = 77
    static let displayName = "Дисплей стенда"
    static let capabilities = ["video", "web", "scene", "set-properties", "mute", "error-codes", "restart-safe", "scene-engines", "options", "playlist", "rules",
                               "clicks", "picture-check", "audio", "screensaver", "layout", "snapshot", "steam-row",
                               "playlist-modes", "playback-rules", "quality", "stop-play", "catalogue",
                               "app-rules", "hotkeys", "profiles", "screensaver-displays", "image", "web-user-files", "reset-web-storage", "set-transition",
                               "pause-picture"]
    /// 1.1.0: the value `pause-picture` of the cover and full-screen rules (listed only for the
    /// steps of 1.1.0, SelfTestOneOneZero.swift).
    static let oneOneZeroCapabilities: Set<String> = ["pause-picture"]
    /// The capabilities of round 3 (the contract's message shapes, RoundThreeAgent.swift): listed
    /// only for the steps of that round.
    static let roundThreeCapabilities: Set<String> = ["app-rules", "hotkeys", "profiles", "screensaver-displays", "image", "web-user-files",
                                                      "reset-web-storage", "set-transition"]
    // Round 3: what the requests of the round were given, and what the status reports for them.
    private var appRules: [[String: Any]] = []
    private var activeAppRule: [String: Any]?
    private var hotkeys: [[String: Any]] = []
    private var loadedProfile: [String: Any]?
    private var webStorageResets: [String] = []
    private var screensaverDisplays: [String: Any] = [:]
    /// The capabilities of increment 11, round 2 (the contract's "WallpaperAgent" of that round):
    /// listed only for the steps of that round, like those of round 1.
    static let roundTwoCapabilities: Set<String> = ["playlist-modes", "playback-rules", "quality", "stop-play", "catalogue"]
    /// The rules of round 2 with the contract's defaults.
    static var roundTwoRules: [String: Any] {
        ["whenFocused": "run", "whenCovered": "pause", "whenFullscreen": "pause", "whenDisplayAsleep": "pause", "audioOutput": true, "audioGain": 50,
         "audioThreshold": 0.0, "safeMode": true, "msaa": "none", "postprocessing": "enabled", "shadows": "medium", "volumetrics": "medium",
         "reflection": true, "textureResolution": "full"]
    }
    private var stoppedByUser = false
    private var restoreSkipped: String?
    private var restores = 0

    /// Round 3: `state.activeAppRule` as the stand-in reports it from now on (nil: none holds).
    func setActiveAppRule(_ rule: [String: Any]?) {
        lock.lock()
        defer { lock.unlock() }
        activeAppRule = rule
    }

    /// Round 3: what `set-app-rules`, `set-hotkeys`, `profile load` and `reset-web-storage` were given last.
    var roundThreeState: (rules: [[String: Any]], hotkeys: [[String: Any]], profile: [String: Any]?, resets: [String], screensaverDisplays: [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        return (appRules, hotkeys, loadedProfile, webStorageResets, screensaverDisplays)
    }

    /// `state.restoreSkipped` as the stand-in reports it from now on (round 2: «Безопасный запуск»).
    func setRestoreSkipped(_ reason: String?) {
        lock.lock()
        defer { lock.unlock() }
        restoreSkipped = reason
    }

    /// How many times `restore` was asked for.
    var restoreCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return restores
    }

    /// The rules as the stand-in holds them.
    var currentRules: [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    /// The playlist the first display plays, as the last `set-playlist` gave it.
    var currentPlaylist: [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return playlist
    }
    /// The capabilities of increment 11, round 1. The stand-in lists them only for the steps of
    /// that round (`setCapability`), so that the steps of the increments before see the agent
    /// they were written against.
    static let roundOneCapabilities: Set<String> = ["snapshot", "steam-row"]

    /// `state.steamRow` as the stand-in reports it from now on (nil: not reported).
    func setSteamRow(_ row: [String: Any]?) {
        lock.lock()
        defer { lock.unlock() }
        steamRow = row
    }

    /// Whether the stand-in holds a snapshot.
    var holdsSnapshot: Bool {
        lock.lock()
        defer { lock.unlock() }
        return snapshotSlot.held
    }

    /// One display of the stand-in's arrangement (increment 7): what `state.displays[]` reports
    /// of it besides its wallpaper. `frame` is in AppKit's global points (y upward).
    struct StandInDisplay {
        var id: Int
        var name: String
        var frame: CGRect
        var pixels: (width: Int, height: Int)
        var main = false
        var builtin = false
    }

    /// The built-in display of this Mac as the stand-in has it.
    static var oneDisplay: [StandInDisplay] {
        [StandInDisplay(id: displayID, name: displayName, frame: CGRect(x: 0, y: 0, width: 1470, height: 956), pixels: (2560, 1664), main: true, builtin: true)]
    }
    static var defaultScreensaver: [String: Any] {
        ["enabled": false, "idleMinutes": 10, "source": "current", "respectMedia": true]
    }
    static var defaultRules: [String: Any] {
        ["onBattery": "keep", "lowPowerMode": "keep", "fps": 30, "sceneScale": 1.0, "pauseWhenCovered": true, "clicks": true, "hideIcons": false, "audio": "on"]
    }
    /// The sound of a stand-in that nobody asked yet: no permission decided, nothing captured.
    static var defaultAudio: [String: Any] {
        ["rule": "on", "permission": "not-determined", "source": "none", "capturing": false, "helper": "not-running", "level": 0.0,
         "demand": [Int](), "rebuilds": 0]
    }
    /// The registry of the stand-in: `wm` first, `mirage` second, and one that is not installed.
    static var engines: [[String: Any]] {
        [["name": "wm", "available": true, "path": "/stand-in/driftglass-scenehost-wm"],
         ["name": "mirage", "available": true, "path": "/stand-in/driftglass-scenehost-mirage"],
         ["name": "lwe", "available": false]]
    }
    /// What the first engine of the stand-in says about every scene: it cannot show it.
    static let wmWords = "2 of 5 objects could not be built"

    init(real: SocketAgentClient) {
        self.real = real
    }

    /// Switches the stand-in on (with a fresh state) or off.
    func setStandIn(_ on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        standIn = on
        received = []
        wallpaper = nil
        options = [:]
        optionsSet = []
        engineRequest = "auto"
        userPaused = false
        playlist = nil
        playlistIndex = 0
        failures = []
        rules = SelfTestAgent.defaultRules.merging(SelfTestAgent.roundTwoRules) { first, _ in first }
        withheld = SelfTestAgent.roundOneCapabilities.union(SelfTestAgent.roundTwoCapabilities).union(SelfTestAgent.roundThreeCapabilities)
        .union(SelfTestAgent.oneOneZeroCapabilities)
        stoppedByUser = false
        restoreSkipped = nil
        restores = 0
        snapshotSlot = (false, nil, [:], [], "auto")
        steamRow = nil
        reportedAnyway = []
        started = Date()
        blankScenes = []
        reportsProperties = false
        audio = SelfTestAgent.defaultAudio
        audioReaders = []
        permissionAnswer = "denied"
        arrangement = SelfTestAgent.oneDisplay
        extras = [:]
        extraPlaylists = [:]
        layout = "separate"
        screensaver = SelfTestAgent.defaultScreensaver
        screensaverActive = false
        idleSeconds = 0
        mediaPlaying = false
        forcedBlock = nil
        mediaHolders = []
        powerHolds = []
        waitingForInput = false
    }

    // MARK: - Increment 7: what the steps make of the world

    /// The displays the stand-in reports from now on. The first must be the display of before
    /// (`displayID`); a display that is gone takes its wallpaper with it.
    func setArrangement(_ displays: [StandInDisplay]) {
        lock.lock()
        defer { lock.unlock() }
        arrangement = displays.isEmpty ? SelfTestAgent.oneDisplay : displays
        let ids = Set(arrangement.map(\.id))
        extras = extras.filter { ids.contains($0.key) }
        extraPlaylists = extraPlaylists.filter { ids.contains($0.key) }
    }

    /// Seconds without input, a video that holds a display-sleep assertion, and a reason that
    /// blocks a start even on request (`locked`, `display-asleep`, `system-screen-saver`; a power rule is `setPowerHolds`).
    func setIdle(_ seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        idleSeconds = seconds
    }

    func setMediaPlaying(_ playing: Bool, heldBy: [String] = []) {
        lock.lock()
        defer { lock.unlock() }
        mediaPlaying = playing
        mediaHolders = playing ? heldBy : []
    }

    /// A power rule holds the wallpapers (`battery`, `low-power`, or both): the displays report
    /// it among their pause reasons and the screensaver as `blockedBy` `battery`, as the agent does.
    func setPowerHolds(_ reasons: [String]) {
        lock.lock()
        defer { lock.unlock() }
        powerHolds = reasons
    }

    func setScreensaverBlock(_ reason: String?) {
        lock.lock()
        defer { lock.unlock() }
        forcedBlock = reason
    }

    /// What the first input does to a screensaver that shows: it ends.
    func endScreensaverByInput() {
        lock.lock()
        defer { lock.unlock() }
        screensaverActive = false
        idleSeconds = 0
        waitingForInput = false
    }

    /// Increment 6: replaces fields of `state.audio` (the stand-in's own invented sound).
    func setAudio(_ fields: [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        for (key, value) in fields { audio[key] = value }
    }

    /// Wallpapers (by the name of their folder) that read the sound; the display that shows one
    /// asks for sound (`demand`).
    func setAudioReaders(_ folders: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        audioReaders = folders
    }

    func setPermissionAnswer(_ answer: String) {
        lock.lock()
        defer { lock.unlock() }
        permissionAnswer = answer
    }

    /// Scenes (by the name of their folder) that load and draw nothing with every engine of the
    /// stand-in: `picture` is `blank` for them and `ok` for every other scene.
    func setBlankScenes(_ folders: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        blankScenes = folders
    }

    /// Lets a wallpaper that shows report its declared properties (see `reportsProperties`).
    func setReportsProperties(_ on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        reportsProperties = on
    }

    /// Lists a capability or leaves it out, as an agent that lacks it would. Without `clicks`
    /// the stand-in neither reports the rule nor knows it in `set-rules`. With `stillReported`
    /// the rule of a capability that is left out stays in the status (an agent from which the
    /// feature was taken out again while its saved rules still carry the name).
    func setCapability(_ name: String, listed: Bool, stillReported: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        if listed { withheld.remove(name) } else { withheld.insert(name) }
        if !listed, stillReported { reportedAnyway.insert(name) } else { reportedAnyway.remove(name) }
    }

    /// What the agent's own menu-bar item does with «Звук» while the stand-in is on: the sound of
    /// the wallpaper that shows changes, and the choice is written into the playlist item it
    /// was set from. No request of the application is involved.
    func menuSound(on: Bool) {
        lock.lock()
        defer { lock.unlock() }
        setShownMuted(!on)
    }

    private func setShownMuted(_ muted: Bool) {
        wallpaper?["muted"] = muted
        guard var list = playlist, var items = list["items"] as? [[String: Any]], playlistIndex < items.count,
              items[playlistIndex]["key"] as? String == wallpaper?["playlistKey"] as? String else { return }
        items[playlistIndex]["muted"] = muted
        list["items"] = items
        playlist = list
    }

    /// The request lines the application sent to the real agent through this transport, without
    /// the status requests.
    var forwardedRequests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return forwarded
    }

    /// The request lines the stand-in got since it was switched on, without the status requests.
    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return received.filter { !$0.contains("\"request\":\"status\"") }
    }

    func lastRequest(named name: String) -> [String: Any]? {
        guard let line = requests.last(where: { $0.contains("\"request\":\"\(name)\"") }) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }

    func send(_ request: AgentRequest, timeout: TimeInterval) throws -> AgentReply {
        lock.lock()
        guard standIn else {
            if request.name != "status" { forwarded.append(request.line) }
            lock.unlock()
            return try real.send(request, timeout: timeout)
        }
        defer { lock.unlock() }
        received.append(request.line)
        let object = (try? JSONSerialization.jsonObject(with: Data(request.line.utf8))) as? [String: Any] ?? [:]
        var reply: [String: Any] = ["ok": true]
        if let refusal = handle(request.name, object) {
            reply = ["ok": false, "error": refusal.error, "code": refusal.code]
        } else if request.name == "audio-permission" {
            reply["permission"] = permissionAnswer
        }
        reply["state"] = state()
        let data = try JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])
        return try AgentReply.parse(line: String(decoding: data, as: UTF8.self))
    }

    // MARK: - Requests

    private typealias Refusal = (error: String, code: String)

    /// The display another than the first one a request names, in the layout `separate`; nil
    /// for the first display, for every display, and while one wallpaper is shared.
    private func extraTarget(_ object: [String: Any]) -> Int? {
        guard layout == "separate", let display = object["display"] as? Int, display != SelfTestAgent.displayID else { return nil }
        return display
    }

    /// Every display but the first gets what the first shows (`set` for all displays).
    private func copyToExtras() {
        guard let shown = wallpaper else { return }
        for display in arrangement.dropFirst() {
            extras[display.id] = Prepared(shown: shown, options: options, named: optionsSet, engine: engineRequest)
            extraPlaylists[display.id] = playlist.map { ($0, playlistIndex) }
        }
    }

    private func handle(_ name: String, _ object: [String: Any]) -> Refusal? {
        if let display = object["display"] as? Int, !arrangement.contains(where: { $0.id == display }) {
            return ("no display with the id \(display)", "no-display")
        }
        let extra = extraTarget(object)
        switch name {
        case "status":
            return nil
        case "set" where extra != nil:
            switch prepare(object) {
            case .failure(let refusal): return refusal
            case .success(let prepared):
                extras[extra ?? 0] = prepared
                extraPlaylists[extra ?? 0] = nil
                return nil
            }
        case "set":
            if let refusal = show(object) { return refusal }
            // A single wallpaper ends the playlist of the display.
            playlist = nil
            failures = []
            if object["display"] == nil { copyToExtras() }
            return nil
        case "set-playlist" where extra != nil:
            guard let list = object["playlist"] as? [String: Any], let items = list["items"] as? [[String: Any]], !items.isEmpty else {
                return ("a playlist needs a name and 1 to 500 items", "bad-request")
            }
            for (index, item) in items.enumerated() {
                if case .success(var prepared) = prepare(item) {
                    prepared.shown["playlistKey"] = item["key"] as? String ?? ""
                    extras[extra ?? 0] = prepared
                    extraPlaylists[extra ?? 0] = (list, index)
                    return nil
                }
            }
            return ("no item of the playlist can be shown", "renderer-failed")
        case "stop" where extra != nil:
            extras[extra ?? 0] = nil
            extraPlaylists[extra ?? 0] = nil
            return nil
        case "mute" where extra != nil:
            guard extras[extra ?? 0] != nil else { return ("no wallpaper is showing", "no-wallpaper") }
            extras[extra ?? 0]?.shown["muted"] = object["muted"] as? Bool ?? true
            return nil
        case "set-options" where extra != nil, "set-properties" where extra != nil, "pause" where extra != nil, "resume" where extra != nil:
            return extras[extra ?? 0] == nil && name != "pause" && name != "resume" ? ("no wallpaper is showing", "no-wallpaper") : nil
        case "next" where extra != nil, "previous" where extra != nil:
            guard let playing = extraPlaylists[extra ?? 0], let items = playing.list["items"] as? [[String: Any]], !items.isEmpty else {
                return ("the display plays no playlist", "no-wallpaper")
            }
            let place = (playing.index + (name == "next" ? 1 : items.count - 1)) % items.count
            if case .success(var prepared) = prepare(items[place]) {
                prepared.shown["playlistKey"] = items[place]["key"] as? String ?? ""
                extras[extra ?? 0] = prepared
                extraPlaylists[extra ?? 0] = (playing.list, place)
            }
            return nil
        case "set-layout":
            guard !withheld.contains("layout") else { return ("unknown request \"set-layout\"", "bad-request") }
            guard let wanted = object["layout"] as? String, ["separate", "clone", "span"].contains(wanted) else {
                return ("\"set-layout\" needs \"layout\": separate, clone or span", "bad-request")
            }
            // Going to `clone` or `span` keeps the wallpaper of the main display; going back to
            // `separate` gives every display its own again (they were kept meanwhile).
            layout = wanted
            return nil
        case "set-screensaver":
            guard !withheld.contains("screensaver") else { return ("unknown request \"set-screensaver\"", "bad-request") }
            return changeScreensaver(object["screensaver"])
        case "screensaver":
            guard !withheld.contains("screensaver") else { return ("unknown request \"screensaver\"", "bad-request") }
            switch object["action"] as? String {
            case "start":
                if let block = requestBlock() {
                    return ("the screensaver cannot be shown now: \(block)", "screensaver-blocked")
                }
                screensaverActive = true
                return nil
            case "stop":
                // An end that was not input: it starts again only after the next input.
                if screensaverActive { waitingForInput = true }
                screensaverActive = false
                return nil
            default:
                return ("\"screensaver\" needs \"action\": start or stop", "bad-request")
            }
        case "set-options":
            guard wallpaper != nil else { return ("no wallpaper is showing", "no-wallpaper") }
            var changed = options
            var named = optionsSet
            for (key, value) in object["options"] as? [String: Any] ?? [:] {
                // `null` puts the option back to its default (contract, "Clarifications").
                if value is NSNull {
                    guard let fallback = SelfTestAgent.defaultOptions(rules: rules)[key]
                        ?? (withheld.contains("playlist-modes") ? nil : SelfTestAgent.roundTwoOptions[key]) else { return ("unknown option \"\(key)\"", "bad-request") }
                    changed[key] = fallback
                    named.remove(key)
                    continue
                }
                if let refusal = SelfTestAgent.optionRefusal(key, value) { return refusal }
                changed[key] = value
                named.insert(key)
            }
            options = changed
            optionsSet = named
            return nil
        case "set-playlist":
            // Round 2 (`playlist-modes`): 1 to 1000 items, each under a key of its own, the name may
            // be empty, and the modes `logon`, `daytime` and `weekday` (at most 7 items).
            let modes = !withheld.contains("playlist-modes")
            guard let list = object["playlist"] as? [String: Any], let listName = list["name"] as? String, modes || !listName.isEmpty,
                  let items = list["items"] as? [[String: Any]], (1...(modes ? 1000 : 500)).contains(items.count) else {
                return ("a playlist needs a name and 1 to 500 items", "bad-request")
            }
            let newMode = ["logon", "daytime", "weekday"].contains(list["mode"] as? String ?? "")
            if newMode, !modes { return ("field \"mode\" takes timer, daily, manual", "bad-request") }
            if list["mode"] as? String == "weekday", items.count > 7 { return ("a playlist of the mode \"weekday\" has at most 7 items", "invalid-property") }
            if modes, Set(items.compactMap { $0["key"] as? String }).count != items.count {
                return ("every item of a playlist needs a key of its own", "bad-request")
            }
            if let mode = list["mode"] as? String, mode == "timer", !((list["interval"] as? Int).map { (10...86_400).contains($0) } ?? false) {
                return ("the interval must be 10 to 86400 seconds", "bad-request")
            }
            // What is showing stays when its key is in the new list: it is not set again and
            // nothing of it is changed (contract, "Clarifications"); the new settings of that
            // item are used the next time the playlist sets it.
            let current = wallpaper?["playlistKey"] as? String
            if list["start"] == nil, let current, let place = items.firstIndex(where: { $0["key"] as? String == current }) {
                playlist = list
                playlistIndex = place
                return nil
            }
            let start = list["start"] as? Int ?? 0
            let refusal = play(list, from: min(max(start, 0), items.count - 1), step: 1)
            if refusal == nil, object["display"] == nil { copyToExtras() }
            return refusal
        case "next", "previous":
            guard let list = playlist, let items = list["items"] as? [[String: Any]], !items.isEmpty else {
                return ("the display plays no playlist", "no-wallpaper")
            }
            let step = name == "next" ? 1 : items.count - 1
            return play(list, from: (playlistIndex + step) % items.count, step: step)
        case "set-rules":
            var changed = rules
            for (key, value) in object["rules"] as? [String: Any] ?? [:] {
                guard changed[key] != nil, !withheld.contains(key), !SelfTestAgent.ruleWithheld(key, withheld) else {
                    return ("unknown rule \"\(key)\"", "bad-request")
                }
                // Round 2: a value the rule does not take is refused, as the agent does it.
                if let setting = EngineSetting(rawValue: key), setting.isRoundTwo || value as? String == "stop" {
                    guard let candidate = PropertyValue(json: value), setting.accepted(candidate, playbackRules: !withheld.contains("playback-rules")) == candidate else {
                        return ("rule \"\(key)\" does not take that value", "invalid-property")
                    }
                }
                changed[key] = value
            }
            rules = changed
            return nil
        case "audio-permission":
            guard !withheld.contains("audio") else { return ("unknown request \"audio-permission\"", "bad-request") }
            audio["permission"] = permissionAnswer
            return nil
        case "mute":
            guard wallpaper != nil else { return ("no wallpaper is showing", "no-wallpaper") }
            // Also written into the playlist item, as the agent does for the request and the menu.
            setShownMuted(object["muted"] as? Bool ?? true)
            return nil
        case "snapshot" where !withheld.contains("snapshot"):
            switch object["action"] as? String {
            case "take":
                snapshotSlot = (true, wallpaper, options, optionsSet, engineRequest)
                return nil
            case "restore":
                guard snapshotSlot.held else { return ("no snapshot is held", "no-snapshot") }
                wallpaper = snapshotSlot.wallpaper
                options = snapshotSlot.options
                optionsSet = snapshotSlot.named
                engineRequest = snapshotSlot.engine
                playlist = nil
                failures = []
                return nil
            case "drop":
                snapshotSlot = (false, nil, [:], [], "auto")
                return nil
            default:
                return ("\"snapshot\" needs \"action\": take, restore or drop", "bad-request")
            }
        case "set-app-rules" where !withheld.contains("app-rules"):
            guard let rules = object["rules"] as? [[String: Any]] else { return ("\"set-app-rules\" needs \"rules\"", "bad-request") }
            appRules = rules
            return nil
        case "set-hotkeys" where !withheld.contains("hotkeys"):
            guard let list = object["hotkeys"] as? [[String: Any]] else { return ("\"set-hotkeys\" needs \"hotkeys\"", "bad-request") }
            hotkeys = list
            return nil
        case "profile" where !withheld.contains("profiles"):
            guard object["action"] as? String == "load", let profile = object["profile"] as? [String: Any] else { return nil }
            loadedProfile = profile
            // What the profile shows on the first display, as a start shows it.
            let entries = (profile["displays"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] } + [profile["all"] as? [String: Any]].compactMap { $0 }
            if let item = entries.first?["wallpaper"] as? [String: Any], case .success(let prepared) = prepare(item) {
                wallpaper = prepared.shown
                options = prepared.options
                playlist = nil
            }
            return nil
        case "reset-web-storage" where !withheld.contains("reset-web-storage"):
            webStorageResets.append(object["path"] as? String ?? "")
            return nil
        case "stop-playback" where !withheld.contains("stop-play"):
            stoppedByUser = true
            return nil
        case "play" where !withheld.contains("stop-play"):
            stoppedByUser = false
            userPaused = false
            return nil
        case "restore" where !withheld.contains("stop-play"):
            restores += 1
            restoreSkipped = nil
            return nil
        case "pause":
            userPaused = true
            return nil
        case "resume":
            userPaused = false
            return nil
        case "stop":
            wallpaper = nil
            playlist = nil
            failures = []
            if object["display"] == nil {
                extras = [:]
                extraPlaylists = [:]
            }
            return nil
        default:
            return ("unknown request \"\(name)\"", "bad-request")
        }
    }

    private static func optionRefusal(_ key: String, _ value: Any) -> Refusal? {
        guard let name = OptionName(rawValue: key) else { return ("unknown option \"\(key)\"", "bad-request") }
        // In range exactly: the agent does not move a value, it answers `invalid-property`.
        guard let candidate = PropertyValue(json: value), OptionValues.accepted(name, candidate) == candidate else {
            return ("option \"\(key)\" does not take that value", "invalid-property")
        }
        return nil
    }

    /// Shows the item at `index` of a playlist, passing over items that cannot be shown; their
    /// texts are kept for the status. When no item can be shown the display shows the error.
    private func play(_ list: [String: Any], from index: Int, step: Int) -> Refusal? {
        let items = list["items"] as? [[String: Any]] ?? []
        var skipped: [[String: Any]] = []
        var place = index
        for _ in 0..<items.count {
            if let refusal = show(items[place]) {
                skipped.append(["key": items[place]["key"] as? String ?? "", "code": refusal.code, "error": refusal.error])
                place = (place + step) % items.count
                continue
            }
            // The key of the item, returned unchanged with the wallpaper it set.
            wallpaper?["playlistKey"] = items[place]["key"] as? String ?? ""
            playlist = list
            playlistIndex = place
            failures = skipped
            return nil
        }
        return skipped.first.map { ($0["error"] as? String ?? "", $0["code"] as? String ?? "renderer-failed") }
    }

    /// A wallpaper as the stand-in keeps it for a display.
    struct Prepared {
        var shown: [String: Any]
        var options: [String: Any]
        var named: Set<String>
        var engine: String
    }

    private enum Preparation {
        case success(Prepared)
        case failure(Refusal)
    }

    /// What `set` does with one item on the first display.
    private func show(_ object: [String: Any]) -> Refusal? {
        switch prepare(object) {
        case .failure(let refusal):
            return refusal
        case .success(let prepared):
            wallpaper = prepared.shown
            options = prepared.options
            optionsSet = prepared.named
            engineRequest = prepared.engine
            userPaused = false
            return nil
        }
    }

    /// Reads an item's `project.json` and refuses what cannot be shown.
    private func prepare(_ object: [String: Any]) -> Preparation {
        func refuse(_ refusal: Refusal) -> Preparation { .failure(refusal) }
        guard let path = object["path"] as? String, path.hasPrefix("/") else { return refuse(("the path must be absolute", "bad-request")) }
        // Round 3 (`image`): a picture file is a wallpaper of the kind `image`.
        if !withheld.contains("image"), AppModel.pictureExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased()) {
            guard FileManager.default.fileExists(atPath: path) else { return refuse(("\(path) does not exist", "invalid-item")) }
            let shown: [String: Any] = ["source": path, "kind": "image", "title": URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                                        "muted": true, "allowNetwork": false]
            return .success(Prepared(shown: shown, options: SelfTestAgent.defaultOptions(rules: rules), named: [], engine: "auto"))
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")),
              let project = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return refuse(("\(folder.lastPathComponent) has no project.json", "invalid-item"))
        }
        let kind = (project["type"] as? String ?? "").lowercased()
        guard ["video", "web", "scene"].contains(kind) else {
            return refuse(("wallpaper type \"\(kind)\" is not supported by the agent (video, web and scene are)", "unsupported-kind"))
        }
        var fresh = SelfTestAgent.defaultOptions(rules: rules)
        var named: Set<String> = []
        for (key, value) in object["options"] as? [String: Any] ?? [:] {
            if let refusal = SelfTestAgent.optionRefusal(key, value) { return refuse(refusal) }
            fresh[key] = value
            named.insert(key)
        }
        let engine = object["engine"] as? String ?? "auto"
        var scene: [String: Any]?
        if kind == "scene" {
            guard engine == "auto" || SelfTestAgent.engines.contains(where: { $0["name"] as? String == engine && $0["available"] as? Bool == true }) else {
                return refuse(("the scene host of \(engine) was not found", "scene-host-missing"))
            }
            // `wm` cannot show the scenes of this stand-in: named alone it fails; under `auto`
            // the next engine shows the scene and the status says what `wm` reported.
            if engine == "wm" { return refuse(("wm: \(SelfTestAgent.wmWords)", "scene-load-failed")) }
            var block: [String: Any] = ["engine": "mirage", "engineVersion": "stand-in", "hostPid": 0, "frames": 90, "fps": 30.0, "gpuMs": 1.2,
                                        "footprintBytes": 160 << 20, "issues": [], "unresolved": [], "host": "running"]
            if engine == "auto" { block["tried"] = [["engine": "wm", "code": "scene-load-failed", "error": SelfTestAgent.wmWords]] }
            // The picture check of increment 5: what the agent found by looking at the frames.
            if blankScenes.contains(folder.lastPathComponent) {
                block["picture"] = "blank"
                block["pictureLooks"] = 4
                block["pictureColour"] = "0 0 0"
            } else {
                block["picture"] = "ok"
                block["pictureLooks"] = 1
            }
            scene = block
        }
        var shown: [String: Any] = ["source": path, "kind": kind, "title": project["title"] as? String ?? folder.lastPathComponent,
                                    "muted": object["muted"] as? Bool ?? true, "allowNetwork": object["allowNetwork"] as? Bool ?? false]
        if let scene { shown["scene"] = scene }
        if reportsProperties { shown["declared"] = SelfTestAgent.declaredProperties(project) }
        return .success(Prepared(shown: shown, options: fresh, named: named, engine: engine))
    }

    /// The user properties a `project.json` declares, in the shape of the agent's status
    /// (`wallpaper.properties`): the label is the text of the file, untranslated, as the agent
    /// sends it.
    static func declaredProperties(_ project: [String: Any]) -> [[String: Any]] {
        let general = project["general"] as? [String: Any] ?? [:]
        let declared = general["properties"] as? [String: Any] ?? [:]
        let ordered = declared.compactMap { name, raw -> (Int, String, [String: Any])? in
            guard let property = raw as? [String: Any] else { return nil }
            return ((property["order"] as? NSNumber)?.intValue ?? 0, name, property)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        return ordered.map { _, name, property in
            let type = (property["type"] as? String ?? "unknown").lowercased()
            var entry: [String: Any] = ["name": name, "type": type, "label": property["text"] as? String ?? name,
                                        "settable": ["color", "slider", "bool", "combo", "textinput"].contains(type), "source": "default"]
            if let value = property["value"] {
                entry["value"] = value
                entry["defaultValue"] = value
            }
            for (key, source) in [("min", "min"), ("max", "max"), ("step", "step"), ("fraction", "fraction")] {
                if let number = property[source] { entry[key] = number }
            }
            if let options = property["options"] as? [[String: Any]] {
                entry["options"] = options.compactMap { option -> [String: Any]? in
                    guard let value = option["value"] else { return nil }
                    return ["label": option["label"] as? String ?? "", "value": value]
                }
            }
            return entry
        }
    }

    // MARK: - The state

    /// What a renderer of the stand-in does with each option: enough variety to see every state
    /// of a control (a video has no frame-rate limit, a page neither rate nor loudness and is
    /// loaded again for the scaling, a scene is loaded again for a new frame-rate limit).
    static func defaultOptions(rules: [String: Any]) -> [String: Any] {
        ["volume": 1.0, "rate": 1.0, "scaling": "fill", "background": "0 0 0", "flip": false, "fps": rules["fps"] ?? 30,
         "color": false, "brightness": 50, "contrast": 50, "saturation": 50, "hue": 50, "filter": "", "filterStrength": 100, "parallax": true]
    }

    /// Round 2: the five options of that round, reported (and taken) only by an agent of it.
    static var roundTwoOptions: [String: Any] { ["audio": true, "position": 50, "panX": 50, "panY": 50, "zoom": 100] }

    /// True for a rule of round 2 whose capability the stand-in leaves out.
    static func ruleWithheld(_ name: String, _ withheld: Set<String>) -> Bool {
        guard let setting = EngineSetting(rawValue: name), setting.isRoundTwo, let capability = setting.capability else { return false }
        return withheld.contains(capability)
    }

    /// Increment 6 as the contract has it: Wallpaper Engine offers no filter for a page, and
    /// parallax only for scenes; the colour settings are taken by every kind.
    static func optionSupport(kind: String) -> [String: String] {
        let colours = ["color": "live", "brightness": "live", "contrast": "live", "saturation": "live", "hue": "live"]
        switch kind {
        case "web":
            // As the real WebRenderer reports it (WallpaperAgent, AgentRenderers/WebRenderer.swift):
            // the loudness of its sound sources, the mirror, the pace of its frames and the colour
            // settings; no rate, no scaling, no bars, no filter, no parallax.
            return ["volume": "live", "rate": "none", "scaling": "none", "background": "none", "flip": "live", "fps": "live",
                    "filter": "none", "filterStrength": "none", "parallax": "none"].merging(colours) { first, _ in first }
        case "scene":
            return ["volume": "live", "rate": "live", "scaling": "live", "background": "live", "flip": "live", "fps": "reload",
                    "filter": "reload", "filterStrength": "live", "parallax": "live"].merging(colours) { first, _ in first }
        default:
            return ["volume": "live", "rate": "live", "scaling": "live", "background": "live", "flip": "live", "fps": "none",
                    "filter": "live", "filterStrength": "live", "parallax": "none"].merging(colours) { first, _ in first }
        }
    }

    /// What `state.displays[].wallpaper` says of a wallpaper.
    private func describe(_ shown: [String: Any], options: [String: Any], named: Set<String>, engine: String) -> [String: Any] {
        var shown = shown
        let kind = shown["kind"] as? String ?? ""
        var renderer: [String: Any] = ["kind": kind, "health": "ok", "notes": []]
        if let scene = shown.removeValue(forKey: "scene") { renderer["scene"] = scene }
        shown["options"] = options
        shown["optionsSet"] = named.sorted()
        shown["optionSupport"] = SelfTestAgent.optionSupport(kind: kind)
        if !withheld.contains("playlist-modes") {
            // Round 2: the five new options are part of what an agent of that round reports.
            shown["options"] = SelfTestAgent.roundTwoOptions.merging(options) { _, set in set }
            let placed = kind == "web" ? "none" : "live"
            shown["optionSupport"] = SelfTestAgent.optionSupport(kind: kind)
                .merging(["audio": kind == "video" ? "none" : "live", "position": placed, "panX": placed, "panY": placed, "zoom": placed]) { first, _ in first }
        }
        if stoppedByUser, !withheld.contains("stop-play") { shown["stopped"] = "user" }
        shown["engine"] = engine
        shown["properties"] = shown.removeValue(forKey: "declared") ?? []
        if !withheld.contains("audio") {
            let folder = URL(fileURLWithPath: shown["source"] as? String ?? "").lastPathComponent
            shown["readsAudio"] = audioReaders.contains(folder)
        }
        if let scene = renderer["scene"] as? [String: Any], scene["picture"] as? String == "blank" {
            // The agent's own words about a blank picture, as its notes carry them.
            renderer["notes"] = ["the scene loaded, but the engine mirage draws nothing: every pixel of its frames was one colour (0 0 0 of 255) during 4 s of playing"]
        }
        if layout == "span", kind == "web", !withheld.contains("layout") {
            // The contract: a page is not stretched; each display shows it at its own size.
            renderer["notes"] = (renderer["notes"] as? [String] ?? []) + ["web pages are not stretched across displays: each display shows the page at its own size"]
        }
        shown["renderer"] = renderer
        return shown
    }

    private func playlistStatus(_ list: [String: Any], index: Int, failures: [[String: Any]]) -> [String: Any]? {
        guard let items = list["items"] as? [[String: Any]], index < items.count else { return nil }
        var status: [String: Any] = ["name": list["name"] as? String ?? "", "count": items.count, "index": index,
                                     "key": items[index]["key"] as? String ?? "", "order": list["order"] as? String ?? "sequence",
                                     "mode": list["mode"] as? String ?? "timer", "times": list["times"] as? [String] ?? [],
                                     "transition": list["transition"] as? String ?? "none", "failures": failures]
        if let interval = list["interval"] as? Int { status["interval"] = interval }
        switch status["mode"] as? String {
        case "timer": status["nextChangeSeconds"] = Double(list["interval"] as? Int ?? 1800)
        case "daily": status["nextChangeSeconds"] = 3600.0
        default: break
        }
        if !withheld.contains("playlist-modes") {
            let mode = status["mode"] as? String
            status["canStep"] = !(mode == "daytime" || mode == "weekday" || items.count < 2)
        }
        return status
    }

    // MARK: - The screensaver (increment 7)

    /// `set-screensaver`: only the names given change; each is checked as the contract has it.
    private func changeScreensaver(_ raw: Any?) -> Refusal? {
        guard let changes = raw as? [String: Any], !changes.isEmpty else { return ("\"set-screensaver\" needs \"screensaver\"", "bad-request") }
        var next = screensaver
        for (key, value) in changes {
            switch key {
            case "enabled", "respectMedia":
                guard let flag = value as? Bool, CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() else { return ("\(key) must be true or false", "bad-request") }
                next[key] = flag
            case "idleMinutes":
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.rounded() == number.doubleValue,
                      (1...120).contains(number.intValue) else { return ("screensaver setting \"idleMinutes\" takes a whole number from 1 to 120", "invalid-property") }
                next[key] = number.intValue
            case "displays" where !withheld.contains("screensaver-displays"):
                for (uuid, entry) in value as? [String: Any] ?? [:] {
                    if entry is NSNull { screensaverDisplays[uuid] = nil } else { screensaverDisplays[uuid] = entry }
                }
            case "source":
                if let word = value as? String, word == "current" {
                    next[key] = "current"
                } else if let item = value as? [String: Any] {
                    // The agent checks the wallpaper as `set` would.
                    if case .failure(let refusal) = prepare(item) { return refusal }
                    next[key] = item
                } else {
                    return ("source must be \"current\" or a wallpaper", "bad-request")
                }
            default:
                return ("unknown screensaver setting \"\(key)\"", "bad-request")
            }
        }
        screensaver = next
        return nil
    }

    /// Something shows on a display: what `current` needs.
    private var anyWallpaper: Bool { wallpaper != nil || !extras.isEmpty }

    /// Why it would not start now; nil when nothing blocks. The agent's order: disabled, what
    /// keeps a request from showing it, a power rule, a video.
    private func screensaverBlock() -> String? {
        if screensaver["enabled"] as? Bool != true { return "disabled" }
        return requestBlock() ?? (!powerHolds.isEmpty ? "battery" : nil) ?? (screensaver["respectMedia"] as? Bool != false && mediaPlaying ? "media" : nil)
    }

    /// What keeps `screensaver start` from showing it (the agent's `requestBlock`).
    private func requestBlock() -> String? {
        if let forcedBlock { return forcedBlock }
        if screensaver["source"] as? String == "current", !anyWallpaper { return "no-wallpaper" }
        if let item = screensaver["source"] as? [String: Any], let path = item["path"] as? String, !FileManager.default.fileExists(atPath: path) { return "no-wallpaper" }
        return nil
    }

    private func screensaverState() -> [String: Any] {
        var state = screensaver
        if !withheld.contains("screensaver-displays"), !screensaverDisplays.isEmpty { state["displays"] = screensaverDisplays }
        state["active"] = screensaverActive
        state["idleSeconds"] = idleSeconds
        if !screensaverActive {
            // `start` asks no more than this: a request is refused only for what makes it unseen.
            if let block = screensaverBlock() {
                state["blockedBy"] = block
                if block == "media", !mediaHolders.isEmpty { state["mediaHeldBy"] = mediaHolders }
            } else if waitingForInput {
                state["waitsForInput"] = true
            } else {
                let minutes = Double(screensaver["idleMinutes"] as? Int ?? 10)
                state["startsIn"] = max(0, minutes * 60 - idleSeconds)
            }
        }
        state["intendedLevel"] = 1000
        return state
    }

    // MARK: - The state

    private func state() -> [String: Any] {
        var displays: [[String: Any]] = []
        let shared = layout != "separate" && !withheld.contains("layout")
        for (place, entry) in arrangement.enumerated() {
            var display: [String: Any] = ["id": entry.id, "name": entry.name, "pointWidth": Int(entry.frame.width), "pointHeight": Int(entry.frame.height)]
            if !withheld.contains("layout") {
                display["uuid"] = place == 0 ? "stand-in-1" : "stand-in-\(entry.id)"
                display["frame"] = ["x": entry.frame.minX, "y": entry.frame.minY, "width": entry.frame.width, "height": entry.frame.height]
                display["pixels"] = ["width": entry.pixels.width, "height": entry.pixels.height]
                display["main"] = entry.main
                display["builtin"] = entry.builtin
            }
            // The first display, every display while one wallpaper is shared: the state of before.
            if place == 0 || shared {
                let held = screensaverActive && !(screensaver["source"] is String)
                let stopped = stoppedByUser && !withheld.contains("stop-play")
                display["playing"] = wallpaper != nil && !userPaused && !held && !stopped
                display["pauseReasons"] = (userPaused ? ["user"] : []) + (wallpaper != nil ? powerHolds : []) + (held ? ["screensaver"] : [])
                    + (stopped ? ["stopped"] : [])
                if let shown = wallpaper { display["wallpaper"] = describe(shown, options: options, named: optionsSet, engine: engineRequest) }
                if let list = playlist { display["playlist"] = playlistStatus(list, index: playlistIndex, failures: failures) }
            } else {
                let prepared = extras[entry.id]
                display["playing"] = prepared != nil
                display["pauseReasons"] = [String]()
                if let prepared { display["wallpaper"] = describe(prepared.shown, options: prepared.options, named: prepared.named, engine: prepared.engine) }
                if let playing = extraPlaylists[entry.id] { display["playlist"] = playlistStatus(playing.list, index: playing.index, failures: []) }
            }
            displays.append(display)
        }
        var sound = audio
        sound["rule"] = rules["audio"] ?? "on"
        if let shown = wallpaper, !withheld.contains("audio"), audioReaders.contains(URL(fileURLWithPath: shown["source"] as? String ?? "").lastPathComponent),
           sound["rule"] as? String == "on", (sound["demand"] as? [Int])?.isEmpty ?? true {
            sound["demand"] = [SelfTestAgent.displayID]
        }
        var state: [String: Any] = ["version": 2, "pid": Int(getpid()), "capabilities": SelfTestAgent.capabilities.filter { !withheld.contains($0) },
                "process": ["footprintBytes": 12 << 20, "uptimeSeconds": Date().timeIntervalSince(started)],
                "sceneEngines": SelfTestAgent.engines,
                "rules": rules.filter { (!withheld.contains($0.key) || reportedAnyway.contains($0.key)) && !SelfTestAgent.ruleWithheld($0.key, withheld) },
                "displays": displays]
        if !withheld.contains("stop-play"), let restoreSkipped { state["restoreSkipped"] = restoreSkipped }
        if !withheld.contains("playback-rules") { state["windowAppOpen"] = true }
        if !withheld.contains("catalogue") { state["catalogue"] = ["file": "missing", "playlists": 0, "recent": 0] as [String: Any] }
        if !withheld.contains("audio") { state["audio"] = sound }
        if !withheld.contains("layout") { state["layout"] = layout }
        if !withheld.contains("screensaver") { state["screensaver"] = screensaverState() }
        if !withheld.contains("steam-row"), let steamRow { state["steamRow"] = steamRow }
        // Round 3.
        if !withheld.contains("app-rules") {
            state["appRules"] = appRules
            if let activeAppRule { state["activeAppRule"] = activeAppRule }
        }
        if !withheld.contains("hotkeys") {
            state["hotkeyRegistrar"] = "test"
            state["hotkeys"] = hotkeys.map { key -> [String: Any] in
                var reported = key
                reported["registered"] = true
                reported["presses"] = 0
                reported["keys"] = ""
                return reported
            }
        }
        if !withheld.contains("snapshot"), snapshotSlot.held {
            state["snapshot"] = ["takenAt": started.timeIntervalSince1970, "layout": layout, "entries": snapshotSlot.wallpaper == nil ? 0 : 1] as [String: Any]
        }
        return state
    }
}
