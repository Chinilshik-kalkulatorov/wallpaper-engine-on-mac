import Foundation

/// The stable codes a failed reply carries next to its text (docs/02-architecture.md, "Increment 3
/// contract"). The text is for people and may change; a client decides by the code and shows the
/// text of a code it does not know.
public enum ErrorCode: String, Codable, Equatable, Sendable, CaseIterable {
    /// The request line itself: not JSON, a missing or mistyped field, a path that is not absolute.
    case badRequest = "bad-request"
    /// The path of a `set` does not exist, or what an item names is not there.
    case notFound = "not-found"
    /// A kind of wallpaper the agent does not show (`application`, a preset of a preset).
    case unsupportedKind = "unsupported-kind"
    /// A media file that cannot be played (no decoder, not a video, a remux that failed).
    case unsupportedMedia = "unsupported-media"
    /// The Wallpaper Engine base files are not in the library, so no scene can be shown.
    case assetsMissing = "assets-missing"
    /// The scene-host executable of the engine was not found.
    case sceneHostMissing = "scene-host-missing"
    /// The scene host ran and the scene did not load (nothing to draw, a broken package).
    case sceneLoadFailed = "scene-load-failed"
    /// A renderer could not start, or stopped working.
    case rendererFailed = "renderer-failed"
    /// A property value the wallpaper does not accept, or a property it does not have.
    case invalidProperty = "invalid-property"
    /// The request needs a wallpaper and none is shown.
    case noWallpaper = "no-wallpaper"
    /// The display named by the request is not attached (or none is).
    case noDisplay = "no-display"
    /// The request was withdrawn by a later one (`stop` while a `set` was prepared, a newer `set`).
    case cancelled = "cancelled"
    /// The agent cannot take the request now (it is shutting down).
    case busy = "busy"
    /// Something in the agent itself went wrong.
    case `internal` = "internal"
    /// Added to the list of the contract: an item folder whose `project.json` is missing, broken
    /// or names nothing usable.
    case invalidItem = "invalid-item"
    /// Added in increment 4, only in `renderer.scene.tried`, never the code of a failed reply: an
    /// engine loaded the scene with parts missing, and another engine, which was compared with
    /// it, shows the scene instead (or did no better, and is named for that).
    case sceneIncomplete = "scene-incomplete"
    /// Added in increment 4: `next` or `previous` for a display that plays no playlist.
    case noPlaylist = "no-playlist"
    /// Added in increment 5 (capability `picture-check`), only in `renderer.scene.tried`, never
    /// the code of a failed reply: an engine loaded the scene and every frame it drew was one
    /// flat colour, so under `auto` another engine was looked at.
    case sceneBlank = "scene-blank"
    /// Added in increment 6: `audio-permission` to an agent that may not touch system sound (the
    /// interlock: its run-time directory is not the application's own), or whose audio helper
    /// could not be started or ended without an answer.
    case audioUnavailable = "audio-unavailable"
    /// Added in increment 7 (capability `screensaver`): `screensaver start` while the screensaver
    /// cannot be seen (the screen is locked, the display sleeps, the system's screen saver runs).
    /// The text names the reason (`state.screensaver.blockedBy`).
    case screensaverBlocked = "screensaver-blocked"
    /// Increment 11 (capability `snapshot`): `snapshot restore` while no snapshot is held.
    case noSnapshot = "no-snapshot"
    /// Round 2 of 1.0.0 (capability `playlist-modes`): `next` or `previous` for a playlist that
    /// cannot step (the mode `daytime`, where the clock names the item; a list of one item).
    case noPlaylistStep = "no-playlist-step"
    /// Round 3 of 1.0.0 (capability `profiles`): `profile load` of a name neither the catalogue
    /// nor the agent knows; an application rule or a hot key whose playlist or profile is not there.
    case noProfile = "no-profile"
}

/// A failure on its way into a reply: the code for programs and the text for people.
public struct Failure: Error, Equatable, Sendable, CustomStringConvertible {
    public let code: ErrorCode
    public let message: String

    public init(_ code: ErrorCode, _ message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { message }

    /// The same failure with a prefix in front of its text (`display 1: ...`).
    public func prefixed(_ prefix: String) -> Failure {
        Failure(code, prefix + message)
    }

    /// Several failures of one request as one: the texts joined, the code of the first.
    public static func joined(_ failures: [Failure]) -> Failure? {
        guard let first = failures.first else { return nil }
        return Failure(first.code, failures.map(\.message).joined(separator: "; "))
    }
}

/// What a running agent really does (`state.capabilities`). A client must not use a feature whose
/// name is absent.
public enum AgentCapability: String, CaseIterable, Sendable {
    case video
    case web
    case scene
    case setProperties = "set-properties"
    case mute
    case errorCodes = "error-codes"
    case restartSafe = "restart-safe"
    /// Increment 4: `state.sceneEngines`, `engine` in `set`, fallback, `renderer.scene.tried`.
    case sceneEngines = "scene-engines"
    /// Increment 4: `options` in `set`, `set-options`, `wallpaper.options` and `optionSupport`.
    case options
    /// Increment 4: `set-playlist`, `next`, `previous`, `state.displays[].playlist`.
    case playlist
    /// Increment 4: `set-rules`, `state.rules`, the pause reasons `battery` and `low-power`.
    case rules
    /// Increment 4, finishing round: the left mouse button on the desktop is forwarded to a
    /// wallpaper that takes clicks; the rule `clicks`, `renderer.web.clickEvents`,
    /// `renderer.scene.clickEvents`, `state.clicks`.
    case clicks
    /// Increment 5: the agent looks at the frames of a scene; `renderer.scene.picture`
    /// (`unchecked`, `ok`, `blank`), the code `scene-blank` in `renderer.scene.tried`, and under
    /// `auto` another engine for a scene whose picture is blank.
    case pictureCheck = "picture-check"
    /// Increment 6: audio response. The rule `audio`, `state.audio`, `wallpaper.readsAudio`, the
    /// request `audio-permission`, and web pages' audio listeners called with the spectrum.
    case audio
    /// Increment 7: the agent's own screensaver. The requests `set-screensaver` and `screensaver`
    /// (`start`, `stop`), `state.screensaver`, the pause reason `screensaver`, the code
    /// `screensaver-blocked`.
    case screensaver
    /// Increment 7: the layouts `separate`, `clone` and `span` (`set-layout`, `state.layout`) and
    /// the display fields `uuid`, `name`, `frame`, `pixels`, `main`, `builtin`.
    case layout
    /// Increment 11: `{"request":"snapshot","action":"take"|"restore"|"drop"}` and
    /// `state.snapshot`. One slot holds what the agent would save now; `restore` applies it the
    /// way a start does.
    case snapshot
    /// Increment 11: `set` (and a playlist item, and the screensaver's item) takes `presetRoot`,
    /// a second read-only root served under `files/` for a web wallpaper;
    /// `wallpaper.presetRoot`, `renderer.web.files`.
    case presetFiles = "preset-files"
    /// Increment 11, amendment of 2026-12-02: the agent runs the row helper
    /// (`driftglass-steamrow patch --if-needed --json`) at its start and after the Steam client
    /// has ended; `state.steamRow`.
    case steamRow = "steam-row"
    /// Round 2 of 1.0.0: the playlist modes `logon`, `daytime` and `weekday`, the playlist
    /// fields `changeOnVideoEnd`, `changeWhilePaused`, `beginFirst`, `intro` and `weekStart`,
    /// `dayEnd` of an item, 1 to 1000 items, the code `no-playlist-step`.
    case playlistModes = "playlist-modes"
    /// Round 2: the rules `whenFocused`, `whenCovered`, `whenFullscreen`, `whenDisplayAsleep`,
    /// `audioOutput`, `audioGain`, `audioThreshold`, `safeMode`, `stop` for `onBattery` and
    /// `lowPowerMode`; `state.displays[].playback`, `state.windowAppOpen`, the pause reasons
    /// `app-focused` and `fullscreen`.
    case playbackRules = "playback-rules"
    /// Round 2: the rule `whenOtherAudio` and the pause reason `other-audio` (probe 4b of
    /// step 0 (b) passed on this Mac: NOTES.md). Announced only by a build that has it.
    case otherAudio = "other-audio"
    /// Round 2: the rules `msaa`, `postprocessing`, `shadows`, `volumetrics`, `reflection` and
    /// `textureResolution`; `renderer.scene.quality`.
    case quality
    /// Round 2: the requests `stop-playback` and `play`, the pause reason `stopped`,
    /// `wallpaper.stopped`; the request `restore` after a skipped restore.
    case stopPlay = "stop-play"
    /// Round 2: the menu's «Недавние обои» and «Сохраненные списки воспроизведения» from
    /// `<run-time>/agent-catalog.json`; `state.catalogue`.
    case catalogue
    /// Round 3 of 1.0.0: `set-app-rules`, `state.appRules`, `state.activeAppRule`, the pause
    /// reason `app-rule`.
    case appRules = "app-rules"
    /// Round 3: `set-hotkeys`, `state.hotkeys`, `state.hotkeyRegistrar`. Only in a build whose
    /// probe 4a of step 0 passed (`HotkeyProbe.passed`; NOTES.md, round 3).
    case hotkeys
    /// Round 3: `profile save|load|delete`, the reply's `profile`, `state.profiles`, the
    /// catalogue's `profiles`, the menu's «Сохраненные профили», the code `no-profile`.
    case profiles
    /// Round 3: `set-screensaver` takes `displays` (a source per display, by UUID).
    case screensaverDisplays = "screensaver-displays"
    /// Round 3: a picture file (png, jpg, jpeg, heic, heif, gif) is a wallpaper of the kind
    /// `image`; `renderer.image`.
    case image
    /// Round 3: a `file` or `directory` property of a web wallpaper takes a file or folder of this
    /// Mac (an absolute path), served read-only under `~user/`.
    case webUserFiles = "web-user-files"
    /// Round 3: `resetStorage` of `set`, and the request `reset-web-storage`.
    case resetWebStorage = "reset-web-storage"
    /// Round 3: `transition` and `transitionSeconds` of `set` («Выцветание»).
    case setTransition = "set-transition"
    /// 1.1.0 (contract rule 3, «sound wins over a covered desktop»): the action `pause-picture`
    /// of `whenCovered` and `whenFullscreen` (the picture is held, the sound plays on; a
    /// wallpaper without sound is held), the defaults `whenCovered` run and `whenFullscreen`
    /// pause-picture, the saved rules moved to them once, `state.displays[].playback
    /// .soundKeptBy` and `.pictureHeldBy` (only where the picture really is held),
    /// `renderer.scene.pictureHeld`.
    case pausePicture = "pause-picture"

    /// What an agent announces: every name, except `scene` when no scene host can be started
    /// (no executable where the agent looks for one), because every scene `set` would then fail
    /// with `scene-host-missing` and a client decides by this list.
    public static func names(sceneHostAvailable: Bool) -> [String] {
        allCases.filter { ($0 != .scene || sceneHostAvailable) && ($0 != .otherAudio || AgentRules.otherAudioSupported)
            && ($0 != .hotkeys || HotkeyProbe.passed) }.map(\.rawValue)
    }
}
