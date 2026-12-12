import AgentCore
import CoreGraphics
import Foundation

// driftglassctl: the reference client of the agent control socket.

/// The agent's version: both are built together (`AgentBuild`, AgentCore).
let clientVersion = AgentBuild.text

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("driftglassctl: \(message)\n".utf8))
    exit(status)
}

let environment = ProcessInfo.processInfo.environment
let invocation: ClientInvocation
do {
    invocation = try ClientInvocation.parse(Array(CommandLine.arguments.dropFirst()),
                                            currentDirectory: FileManager.default.currentDirectoryPath,
                                            home: FileManager.default.homeDirectoryForCurrentUser.path)
} catch {
    fail("\(error)\n\n\(ClientInvocation.usage)", status: 64)
}

let socketPath = invocation.socketPath ?? RuntimePaths.resolve(environment: environment).socket.path

func megabytes(_ bytes: UInt64) -> String {
    String(format: "%.1f MB", Double(bytes) / 1_048_576)
}

func describe(_ state: AgentState) -> String {
    var lines: [String] = []
    lines.append("agent pid \(state.pid), window level \(state.level) (\(state.levelValue)), "
        + "footprint \(megabytes(state.process.footprintBytes)), cpu \(String(format: "%.2f", state.process.cpuSeconds)) s "
        + "in \(String(format: "%.0f", state.process.uptimeSeconds)) s")
    if let capabilities = state.capabilities {
        lines.append("can do: \(capabilities.joined(separator: ", "))")
    }
    if let engines = state.sceneEngines {
        lines.append("scene engines, in order: " + (engines.isEmpty ? "none" : engines.map {
            $0.available ? $0.name : "\($0.name) (no host)"
        }.joined(separator: ", ")))
    }
    if let skipped = state.restoreSkipped {
        lines.append("restore skipped: \(skipped)")
    }
    if let rules = state.rules {
        lines.append(describe(rules: rules, power: state.power))
    }
    if let clicks = state.clicks {
        lines.append(describe(clicks: clicks, rule: state.rules?.clicks))
    }
    if let audio = state.audio {
        lines.append(describe(audio: audio))
    }
    if let screensaver = state.screensaver {
        lines.append(describe(screensaver: screensaver))
    }
    if let layout = state.layout {
        lines.append(describe(layout: layout, span: state.span, split: state.testSplitDisplays))
    }
    if let snapshot = state.snapshot {
        lines.append("snapshot: held (layout \(snapshot.layout), \(snapshot.entries) saved wallpaper(s) or playlist(s), taken "
            + "\(String(format: "%.0f", max(0, Date().timeIntervalSince1970 - snapshot.takenAt))) s ago)")
    }
    if let row = state.steamRow {
        var text = "steam row: installed \(row.installed), patched \(row.patched), Steam client \(row.steamRunning ? "runs" : "does not run"); "
            + "the helper ran \(row.runs) time(s), last result \(row.lastResult)"
        if let at = row.lastRunAt { text += " (\(String(format: "%.0f", max(0, Date().timeIntervalSince1970 - at))) s ago)" }
        if row.running { text += ", running now" }
        if let detail = row.lastDetail { text += ": \(detail)" }
        lines.append(text)
    }
    if let catalogue = state.catalogue, catalogue.file != "missing" {
        lines.append("catalogue: \(catalogue.file), \(catalogue.playlists) saved playlist(s), \(catalogue.recent) recent wallpaper(s)"
            + (catalogue.problem.map { " (\($0))" } ?? ""))
    }
    if state.windowAppOpen == true { lines.append("window application: open (no rule unloads a wallpaper meanwhile)") }
    if state.displays.isEmpty { lines.append("no display") }
    for display in state.displays {
        lines.append("display \(display.id) \"\(display.name)\": \(display.pointWidth)x\(display.pointHeight) pt, "
            + "video layer \(display.layerPixelWidth)x\(display.layerPixelHeight) px (scale \(String(format: "%.3f", display.layerScale))), "
            + "window \(display.windowNumber.map(String.init) ?? "none")\(display.windowVisible ? "" : " (hidden)")")
        if let place = describe(place: display) { lines.append(place) }
        if let wallpaper = display.wallpaper {
            let sound = wallpaper.muted ? "muted" : "with sound"
            if wallpaper.kind == "video" {
                lines.append("  wallpaper: \(wallpaper.title) [\(wallpaper.kind), \(wallpaper.codec) \(wallpaper.videoWidth)x\(wallpaper.videoHeight), "
                    + "\(String(format: "%.2f", wallpaper.frameRate)) fps, \(String(format: "%.2f", wallpaper.duration)) s, \(sound)]")
            } else if wallpaper.kind == "web" {
                lines.append("  wallpaper: \(wallpaper.title) [\(wallpaper.kind), \(sound), network \(wallpaper.allowNetwork == true ? "allowed" : "off")]")
            } else {
                lines.append("  wallpaper: \(wallpaper.title) [\(wallpaper.kind), \(sound)]")
            }
            lines.append("  source: \(wallpaper.source)")
            if let options = wallpaper.options {
                let support = wallpaper.optionSupport
                func entry(_ name: String, _ value: String) -> String {
                    "\(name)=\(value)" + (support.map { " [\($0.reach(of: name).rawValue)]" } ?? "")
                }
                lines.append("  options: " + [entry("volume", ControlValue.number(options.volume).displayText),
                                               entry("rate", ControlValue.number(options.rate).displayText),
                                               entry("scaling", options.scaling), entry("background", "\"\(options.background)\""),
                                               entry("flip", options.flip ? "true" : "false"),
                                               entry("fps", String(options.fps))].joined(separator: "  "))
                func number(_ value: Double) -> String { ControlValue.number(value).displayText }
                lines.append("  Wallpaper Engine options: " + [entry("color", options.color ? "true" : "false"),
                                                                entry("brightness", number(options.brightness)),
                                                                entry("contrast", number(options.contrast)),
                                                                entry("saturation", number(options.saturation)),
                                                                entry("hue", number(options.hue)),
                                                                entry("filter", "\"\(options.filter)\""),
                                                                entry("filterStrength", number(options.filterStrength)),
                                                                entry("parallax", options.parallax ? "true" : "false")].joined(separator: "  "))
            }
            if let preset = wallpaper.preset {
                lines.append("  preset of Workshop item \(preset.dependency): \(preset.base)")
            }
            if let root = wallpaper.presetRoot {
                lines.append("  preset files: \(root) (served under files/ behind the item's own)")
            }
            if wallpaper.remuxed {
                lines.append("  playing the remuxed copy: \(wallpaper.playbackFile)")
            }
            let where_: String
            switch wallpaper.kind {
            case "video": where_ = "at \(String(format: "%.2f", wallpaper.position)) s, \(wallpaper.loopCount) loops completed"
            case "scene": where_ = "scene clock \(String(format: "%.1f", wallpaper.position)) s"
            case "image": where_ = (wallpaper.renderer?.image?.animated == true ? "an animated picture" : "a still picture")
            default: where_ = "\(String(format: "%.0f", wallpaper.position)) s since the load"
            }
            if display.playing {
                lines.append("  state: playing, \(where_)")
            } else if display.pauseReasons.isEmpty {
                lines.append("  state: not advancing, \(where_)")
            } else {
                lines.append("  state: paused (\(display.pauseReasons.joined(separator: ", "))), \(where_)")
            }
            if let unloaded = wallpaper.unloaded {
                lines.append("  unloaded: \(unloaded)")
            }
            // Round 2 of 1.0.0: stop-playback and the playback rules.
            if let stopped = wallpaper.stopped {
                lines.append("  stopped: \(stopped) (the wallpaper stays chosen; " + (stopped == "user" ? "play loads it again)" : "it is loaded again when the condition ends)"))
            }
            if wallpaper.mutedByRule == true {
                lines.append("  sound: silenced by the rules" + ((display.playback?.mutedBy.isEmpty ?? true) ? "" : " (\(display.playback?.mutedBy.joined(separator: ", ") ?? ""))"))
            }
            if let kept = display.playback?.soundKeptBy, !kept.isEmpty {
                // 1.1.0 (review): worded by what happened; only a scene host that slows down holds the picture.
                let held = display.playback?.pictureHeldBy?.isEmpty == false
                lines.append("  rules: the sound plays on; " + (held ? "only the picture is held (at most \(PictureHold.sceneFrameRate) frames a second)"
                                                                   : "the picture is not held, the wallpaper plays on as it is")
                             + " (\(kept.joined(separator: ", ")))")
            }
            if let playback = display.playback, !playback.stopHeldBack.isEmpty {
                lines.append("  rules: stop held back while the window is open (\(playback.stopHeldBack.joined(separator: ", ")))")
            }
            if let quality = wallpaper.renderer?.scene?.quality {
                lines.append("  quality: " + (quality.support == SceneQualityStatus.supportNone
                    ? "this scene host has no quality settings (the rules change nothing here)"
                    : "taken by the host" + (quality.withoutEffect.isEmpty ? "" : "; without effect on this scene: \(quality.withoutEffect.joined(separator: ", "))")))
            }
            if wallpaper.readsAudio == true {
                lines.append("  reads sound: yes (audio response)")
            }
            lines.append(contentsOf: describe(renderer: wallpaper.renderer))
            for property in wallpaper.properties ?? [] {
                lines.append(describe(property))
            }
            for issue in wallpaper.issues ?? [] {
                lines.append("  note: \(issue)")
            }
        } else {
            lines.append("  wallpaper: none")
        }
        if let playlist = display.playlist {
            lines.append(contentsOf: describe(playlist: playlist))
        }
        if let error = display.error {
            lines.append("  last error: \(error)")
        }
    }
    // Titles, labels and values come from the item's files: control characters in them must not
    // reach the terminal.
    return lines.map { LogText.sanitized($0, limit: 2000) }.joined(separator: "\n")
}

func describe(rules: AgentRules, power: PowerState?) -> String {
    // Every rule under its own name; `pauseWhenCovered` is the old spelling of `whenCovered`.
    var text = "rules: " + AgentRules.names.filter { $0 != "pauseWhenCovered" }.map { "\($0) \(rules.text(of: $0))" }.joined(separator: ", ")
    if let power {
        text += "; power: \(power.onBattery ? "battery" : "mains")\(power.lowPowerMode ? ", Low Power Mode on" : "")"
    }
    return text
}

/// The line about audio response, in words.
func describe(audio: AudioStatus) -> String {
    let summary: String
    switch audio.summary {
    case .off: summary = "off (the rule audio is off: nothing is captured, listeners get silence)"
    case .listening: summary = "listening"
    case .waitingForPermission: summary = "waiting for the permission (System Audio Recording)"
    case .noPermission: summary = "no permission (System Settings, Privacy & Security, Screen & System Audio Recording)"
    case .nobodyListens: summary = "no wallpaper listens now"
    case .noSource: summary = "a wallpaper listens, but this agent has no source of sound"
    case .failed: summary = "capture failed"
    }
    var text = "audio: \(summary); source \(audio.source), permission \(audio.permission), "
        + (audio.capturing ? "capturing" : "not capturing")
        + ", helper \(audio.helper)" + (audio.helperPid.map { " (pid \($0))" } ?? "")
    if let rate = audio.sampleRate {
        text += ", \(Int(rate)) Hz " + (audio.channels == 1 ? "mono" : "stereo")
    }
    text += ", level \(String(format: "%.2f", audio.level))"
    text += audio.demand.isEmpty ? ", no display asks" : ", asked by display \(audio.demand.map(String.init).joined(separator: ", "))"
    if audio.wanted, audio.demand.isEmpty { text += " (stopping after the grace)" }
    if audio.listeners > 0 { text += ", \(audio.listeners) web listener(s), \(audio.deliveries) deliveries" }
    if audio.rebuilds > 0 { text += ", \(audio.rebuilds) rebuild(s)" }
    if let ring = audio.ring { text += "; ring \(ring)" }
    if let error = audio.lastError { text += "; last error: \(error)" }
    return text
}

/// The line about the layout, in words.
func describe(layout: String, span: SpanState?, split: Int?) -> String {
    var text = "layout: "
    switch layout {
    case "separate": text += "separate (each display its own wallpaper)"
    case "clone": text += "clone (one wallpaper on every display, each drawing its own copy)"
    case "span":
        text += "span (one wallpaper across all displays)"
        if let span {
            text += "; box \(points(span.frame)), drawn at \(span.pixels.width)x\(span.pixels.height) px"
                + (span.scaled ? " (smaller than the box: scaled up)" : "")
        }
    default: text += layout
    }
    if let split { text += "; TEST HOOK: the display is split into \(split) part(s)" }
    return text
}

func points(_ frame: DisplayFrame) -> String {
    func number(_ value: Double) -> String { ControlValue.number(value).displayText }
    return "\(number(frame.width))x\(number(frame.height)) pt at \(number(frame.x)),\(number(frame.y))"
}

/// Where a display is, in words (capability `layout`).
func describe(place display: DisplayState) -> String? {
    guard let frame = display.frame else { return nil }
    var text = "  place: \(points(frame))"
    if let pixels = display.pixels { text += ", \(pixels.width)x\(pixels.height) px" }
    var marks: [String] = []
    if display.main == true { marks.append("main") }
    if display.builtin == true { marks.append("built-in") }
    if let uuid = display.uuid { marks.append("uuid \(uuid)") }
    if !marks.isEmpty { text += " (\(marks.joined(separator: ", ")))" }
    if let part = display.spanPart { text += "; shows the part \(points(part)) of the span" }
    return text
}

/// The line about the screensaver, in words: its settings and what it does now.
func describe(screensaver: ScreensaverStatus) -> String {
    let shows: String
    switch screensaver.source {
    case .current: shows = "the current wallpapers"
    case .item(let item): shows = item.path + (item.muted ? "" : " (with sound)")
    }
    var text = "screensaver: \(screensaver.enabled ? "on" : "off"), after \(screensaver.idleMinutes) min without input, shows \(shows), "
        + (screensaver.respectMedia ? "not while a video plays" : "also while a video plays")
        + "; \(screensaver.summary); idle \(String(format: "%.0f", screensaver.idleSeconds)) s"
        + (screensaver.idleSource == "system" ? "" : " (\(screensaver.idleSource))")
    if screensaver.active {
        text += "; level \(screensaver.level.map(String.init) ?? "?")"
        if screensaver.hiddenTestWindows {
            text += " (test agent: below the desktop picture; a real agent would use \(screensaver.intendedLevel))"
        } else {
            text += (screensaver.tookKeyboard ? ", keyboard taken" : "") + (screensaver.cursorHidden ? ", cursor hidden" : "")
        }
    }
    for (uuid, source) in (screensaver.displays ?? [:]).sorted(by: { $0.key < $1.key }) {
        switch source {
        case .current: text += "; display \(uuid): its own wallpaper"
        case .item(let item): text += "; display \(uuid): \(item.path)"
        }
    }
    if let ended = screensaver.endedBy { text += "; last ended by \(ended)" }
    if let error = screensaver.error { text += "; last error\(screensaver.errorCode.map { " [\($0)]" } ?? ""): \(error)" }
    return text
}

/// The line about clicks on the desktop: whether the mouse button is watched now, and what became
/// of the presses the agent was told of since it started.
func describe(clicks: ClickState, rule: Bool?) -> String {
    var text = "clicks: the left mouse button is "
        + (clicks.monitoring ? "watched (a wallpaper that takes clicks is playing)"
            : "not watched (\(rule == false ? "the rule clicks is off" : "no wallpaper that takes clicks is playing"))")
    text += "; \(clicks.presses) press(es) seen since the agent started, \(clicks.forwarded) forwarded to a wallpaper, "
        + "\(clicks.ignored) not on the desktop"
    if let last = clicks.lastIgnored { text += " (the last one: \(last))" }
    if clicks.hookPresses > 0 { text += "; \(clicks.hookPresses) of the presses came from the test hook" }
    return text
}

func describe(playlist: PlaylistState) -> [String] {
    var schedule = playlist.mode
    if let interval = playlist.interval { schedule += " every \(interval) s" }
    if let times = playlist.times { schedule += " at \(times.joined(separator: ", "))" }
    var lines = ["  playlist \"\(playlist.name)\": item \(playlist.index + 1) of \(playlist.count)"
        + (playlist.key.map { " (key \($0))" } ?? " (nothing shows)") + ", \(playlist.order), \(schedule), transition \(playlist.transition)"
        + (playlist.transitionSeconds.map { " \(ControlValue.number($0).displayText) s" } ?? "")]
    if let next = playlist.nextChangeSeconds {
        lines.append("  next change in \(String(format: "%.0f", next)) s of being seen" + (next == 0 ? " (when the wallpaper is seen again)" : ""))
    }
    for failure in playlist.failures {
        lines.append("  skipped \(failure.key) [\(failure.code)]: \(failure.error)")
    }
    return lines
}

/// One line per declared property: name, value in force, where it comes from, and what it accepts.
func describe(_ property: PropertyState) -> String {
    var text = "  property \(property.name) = \(property.value?.displayText ?? "(no value)") [\(property.type)"
    if property.source != "default" { text += ", \(property.source)" }
    if let min = property.min, let max = property.max {
        text += ", \(ControlValue.number(min).displayText) to \(ControlValue.number(max).displayText)"
    }
    if property.fraction == false { text += ", whole numbers" }
    if let options = property.options, !options.isEmpty {
        text += ", one of " + options.map { $0.value.displayText }.joined(separator: " ")
    }
    if !property.settable { text += ", cannot be set" }
    text += "]"
    if property.label != property.name { text += " \(property.label)" }
    return text
}

func describe(renderer: RendererStatus?) -> [String] {
    guard let renderer else { return [] }
    var lines: [String] = []
    if renderer.health != "ok" {
        lines.append("  renderer: \(renderer.health)\(renderer.failure.map { " (\($0))" } ?? "")")
    }
    for note in renderer.notes { lines.append("  note: \(note)") }
    if let held = renderer.held {
        let cpu = held.cpuSeconds.map { String(format: "%.2f s of CPU", $0) } ?? "CPU not known"
        lines.append("  held \(String(format: "%.0f", held.seconds)) s, \(cpu) meanwhile, \(held.keepsPicture ? "picture kept" : "no picture")")
    }
    if let video = renderer.video {
        lines.append("  player: rate \(video.rate) (plays at \(video.playbackRate)), volume \(video.volume), picture "
            + "\(Int(video.pictureWidth))x\(Int(video.pictureHeight)) pt at \(Int(video.pictureX)),\(Int(video.pictureY))"
            + (video.flipped ? ", mirrored" : ""))
    }
    if let image = renderer.image {
        lines.append("  picture: \(image.originalWidth)x\(image.originalHeight) px" + (image.width != image.originalWidth ? " (shown from \(image.width)x\(image.height))" : "")
            + (image.animated ? ", \(image.frames) frames" : "") + ", placed "
            + "\(Int(image.pictureWidth))x\(Int(image.pictureHeight)) pt at \(Int(image.pictureX)),\(Int(image.pictureY))"
            + (image.flipped ? ", mirrored" : ""))
    }
    if let web = renderer.web {
        if let limit = web.frameLimit {
            lines.append("  page playback: volume factor \(web.volume ?? 1) on \(web.mediaElements ?? 0) media element(s) and "
                + "\(web.audioContexts ?? 0) audio context(s); animation frames limited to \(limit) per second"
                + (web.animationFramesPerSecond.map { ", \(Int($0)) ran in the last second" } ?? "")
                + (web.flipped == true ? "; mirrored" : ""))
        }
        lines.append("  page: \(web.entry) as \(web.origin), \(web.loaded ? "loaded" : "not loaded"), "
            + "document \(web.visibility ?? "not asked yet"), storage \(web.dataStore ?? "not kept")")
        var api: [String] = []
        if web.api.applyUserProperties { api.append("applyUserProperties") }
        if web.api.applyGeneralProperties { api.append("applyGeneralProperties") }
        if web.api.setPaused { api.append("setPaused") }
        lines.append("  listener: \(api.isEmpty ? "none" : api.joined(separator: ", ")); properties "
            + "\(web.api.propertiesDelivered ? "handed over" : "not handed over"); frame rate announced \(web.announcedFrameRate); "
            + "pointer events \(web.pointerEvents)" + (web.clickEvents.map { ", clicks \($0)" } ?? ""))
        if !web.api.requestedUnsupported.isEmpty {
            lines.append("  asked for, not supported: \(web.api.requestedUnsupported.joined(separator: ", "))")
        }
        func list(_ hosts: [WebStatus.HostCount]) -> String {
            hosts.prefix(8).map { "\($0.host) x\($0.count)" }.joined(separator: ", ") + (hosts.count > 8 ? ", ..." : "")
        }
        if let files = web.files {
            lines.append("  files: \(files.answered) answered, \(files.unanswered) unanswered; under files/: \(files.underFiles) asked, "
                + "\(files.underFilesUnanswered) unanswered" + (files.presetRoot ? ", \(files.fromPreset) from the preset" : ""))
        }
        if web.network.allowed {
            lines.append("  network: allowed for this wallpaper")
        } else if web.network.blockedRequests == 0 {
            lines.append("  network: off, no request blocked")
        } else {
            lines.append("  network: off, \(web.network.blockedRequests) request(s) blocked: \(list(web.network.blockedHosts))")
        }
        if web.network.refusedNavigations > 0 {
            lines.append("  navigations and new windows refused: \(web.network.refusedNavigations): \(list(web.network.refusedHosts))")
        }
    }
    if let scene = renderer.scene {
        var hostText: String
        switch scene.host {
        case "ended":
            hostText = "ended while held" + (scene.showsKeptPicture ? ", a small picture of the last frame is shown" : "")
        default:
            hostText = "\(scene.host), pid \(scene.hostPid), footprint \(megabytes(scene.footprintBytes))"
        }
        lines.append("  scene: engine \(scene.engine) \(scene.engineVersion.isEmpty ? "(version not known yet)" : scene.engineVersion)"
            + (scene.requested.map { $0 == scene.engine ? " (asked for)" : " (asked for: \($0))" } ?? "") + ", host \(hostText)")
        if let choice = scene.choice { lines.append("  engine choice: \(choice)") }
        for attempt in scene.tried ?? [] {
            lines.append("  tried \(attempt.engine) [\(attempt.code)]: \(attempt.error)")
        }
        switch scene.picture {
        case "ok"?:
            lines.append("  picture: ok (the frames show more than one colour; \(scene.pictureLooks ?? 0) look(s))")
        case "blank"?:
            lines.append("  picture: BLANK: the scene loaded, but every pixel of its frames was one colour"
                + (scene.pictureColour.map { " (\($0) of 255)" } ?? "") + "; the scene draws nothing with this engine so far "
                + "(it is looked at again every \(Int(PictureCheck.againEvery)) s of playing)")
        case "unchecked"?:
            if let note = renderer.notes.first(where: { $0.hasPrefix(PictureCheck.unreadableNote) }) {
                // The frames cannot be looked at: no look will come for as long as this host runs.
                lines.append("  picture: NOT CHECKED: \(note)")
            } else if scene.pictureWaitsForSound == true {
                lines.append("  picture: not checked yet: the scene reads sound and has heard none, so its picture is not judged "
                    + "until it hears some (\(scene.pictureLooks ?? 0) of 4 looks counted)")
            } else {
                lines.append("  picture: not checked yet (\(scene.pictureLooks ?? 0) of 4 looks; they are taken at 1, 2, 3 and 4 s "
                    + "of the scene's playing time)")
            }
        default:
            break
        }
        if scene.readsAudio != nil || scene.audioFeed != nil {
            var text = "  sound: "
            if scene.readsAudio == true {
                text += scene.hearsSound == true ? "the scene reads the spectrum and HEARS SOUND" : "the scene reads the spectrum, hears nothing now"
            } else {
                text += scene.readsAudio == false ? "the scene does not read the spectrum" : "the host does not say whether the scene reads it"
            }
            text += "; host told: \(scene.audioFeed ?? "nothing yet")"
            if let frames = scene.audioFrames { text += ", \(frames) frames handed to the engine" }
            if let peak = scene.audioPeak { text += ", peak \(String(format: "%.3f", peak))" }
            lines.append(text)
        }
        if scene.still == true {
            lines.append("  the picture does not change: the engine draws on demand and publishes no frame (\(scene.unchangedTicks ?? 0) ticks so far)")
        }
        if let width = scene.sceneWidth, let height = scene.sceneHeight {
            lines.append("  scene size \(width)x\(height); scaling done by the \(scene.scalingBy ?? "?"); the host takes: "
                + ((scene.hostTakes ?? []).isEmpty ? "nothing optional" : (scene.hostTakes ?? []).joined(separator: ", ")))
        }
        lines.append("  frames: \(scene.frames) shown at \(scene.width)x\(scene.height), \(String(format: "%.1f", scene.fps)) fps "
            + "(cap \(scene.frameRate)), \(String(format: "%.2f", scene.gpuMs)) ms of GPU per frame, "
            + "\(scene.skippedFrames) skipped by the host, \(scene.droppedFrames) dropped")
        var hostLine = "  hosts: \(scene.hostStarts) started, \(scene.hostEndsWhileHeld) ended while held "
            + "(after \(String(format: "%.0f", scene.idleSeconds)) s unseen)"
        if let seconds = scene.lastStartSeconds { hostLine += String(format: "; the last start took %.2f s to its first frame", seconds) }
        lines.append(hostLine)
        if let drawable = scene.drawableObjects, let built = scene.layersBuilt {
            lines.append("  objects: \(built) of \(drawable) built; pointer events \(scene.pointerEvents)")
        }
        if let clicks = scene.clickEvents {
            lines.append("  clicks: \(clicks) forwarded to the host"
                + (scene.takesClicks == false ? " (this host takes no mouse button: it does not list buttons)" : ""))
        }
        for issue in scene.issues { lines.append("  issue: \(issue)") }
        for path in scene.unresolved { lines.append("  not found: \(path)") }
    }
    for process in renderer.processes {
        lines.append("  helper \(process.role) pid \(process.pid): footprint \(megabytes(process.footprintBytes)), "
            + "cpu \(String(format: "%.2f", process.cpuSeconds)) s in \(String(format: "%.0f", process.ageSeconds)) s")
    }
    return lines
}

func send(_ request: ControlRequest, timeout: TimeInterval) -> (line: String, reply: ControlReply) {
    let line: String
    do {
        line = try ControlSocketClient.roundTrip(line: request.encodedLine(), socketPath: socketPath, timeout: timeout)
    } catch {
        fail("\(error)", status: 2)
    }
    do {
        return (line, try ControlReply.decode(line: line))
    } catch {
        fail("the agent sent a reply this client does not understand: \(line)", status: 2)
    }
}

/// The window stack around the desktop levels, as the window server reports it. Bounds, layer and
/// owner need no Screen Recording permission; titles do.
///
/// The on-screen list is ordered front to back. Windows of other Spaces (`offScreen`) are listed
/// after it; the window server gives no meaningful order for them, only their layer.
func printWindows(all: Bool, offScreen: Bool) {
    let desktop = Int(CGWindowLevelForKey(.desktopWindow))
    let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
    print("levels: desktop \(desktop), desktop icons \(icons) (desktop+\(icons - desktop)); screen recording access: \(CGPreflightScreenCaptureAccess())")
    guard let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
        fail("CGWindowListCopyWindowInfo returned nothing", status: 1)
    }

    func line(_ window: [String: Any], index: String) -> String? {
        let layer = (window[kCGWindowLayer as String] as? Int) ?? 0
        let owner = (window[kCGWindowOwnerName as String] as? String) ?? "?"
        let pid = (window[kCGWindowOwnerPID as String] as? Int) ?? 0
        let number = (window[kCGWindowNumber as String] as? Int) ?? 0
        let alpha = (window[kCGWindowAlpha as String] as? Double) ?? -1
        let bounds = (window[kCGWindowBounds as String] as? [String: Any]) ?? [:]
        let isAgent = owner == "driftglass-agent"
        if !all && layer >= 0 && !isAgent { return nil }
        // Titles are only readable with Screen Recording permission, and only those of system-level
        // windows are printed: titles of the owner's documents are nobody's business here.
        let title = (layer < 0 || isAgent) ? ((window[kCGWindowName as String] as? String) ?? "") : ""
        func value(_ key: String) -> Int { (bounds[key] as? NSNumber)?.intValue ?? 0 }
        let relative: String
        if layer < -1_000_000 {
            let delta = layer - desktop
            relative = "desktop\(delta >= 0 ? "+" : "")\(delta)"
        } else {
            relative = "layer \(layer)"
        }
        func pad(_ text: String, _ width: Int) -> String {
            text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
        }
        return "\(pad(index, 4)) \(pad(relative, 12)) \(pad(owner, 28)) pid \(pad(String(pid), 6)) window \(pad(String(number), 6)) "
            + "\(value("Width"))x\(value("Height")) at \(value("X")),\(value("Y")) alpha \(String(format: "%.2f", alpha))"
            + "\(title.isEmpty ? "" : " \"\(title)\"")\(isAgent ? "  <== agent" : "")"
    }

    print("on-screen windows, front to back (\(onScreen.count) in total\(all ? "" : "; showing layers below 0 and the agent's own")):")
    var hidden = 0
    for (offset, window) in onScreen.enumerated() {
        if let text = line(window, index: String(offset + 1)) {
            print(text)
        } else {
            hidden += 1
        }
    }
    if !all {
        print("(\(hidden) on-screen windows at layer 0 or above, not owned by the agent, are not listed)")
    }

    guard offScreen else { return }
    let onScreenNumbers = Set(onScreen.compactMap { $0[kCGWindowNumber as String] as? Int })
    guard let everything = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return }
    let others = everything.filter { window in
        guard let number = window[kCGWindowNumber as String] as? Int else { return false }
        return !onScreenNumbers.contains(number)
    }.sorted { (($0[kCGWindowLayer as String] as? Int) ?? 0) > (($1[kCGWindowLayer as String] as? Int) ?? 0) }
    print("windows not on screen (other Spaces, hidden), sorted by layer; their order within a layer is not known:")
    for window in others {
        if let text = line(window, index: "-") { print(text) }
    }
}

switch invocation.action {
case .help:
    print(ClientInvocation.usage)
case .version:
    print("driftglassctl \(clientVersion)")
case .windows(let all, let offScreen):
    printWindows(all: all, offScreen: offScreen)
case .engines:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let engines = reply.state.sceneEngines {
        for engine in engines { print("\(engine.name)\t\(engine.path ?? "no host executable found")") }
    } else {
        fail("the agent (pid \(reply.state.pid)) does not list its scene engines: it is older than 0.4", status: 1)
    }
case .rules:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let rules = reply.state.rules {
        print(describe(rules: rules, power: reply.state.power))
        if let clicks = reply.state.clicks { print(describe(clicks: clicks, rule: rules.clicks)) }
        if let audio = reply.state.audio { print(describe(audio: audio)) }
    } else {
        fail("the agent (pid \(reply.state.pid)) has no rules: it does not list the capability rules", status: 1)
    }
case .screensaver:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let screensaver = reply.state.screensaver {
        print(LogText.sanitized(describe(screensaver: screensaver), limit: 2000))
    } else {
        fail("the agent (pid \(reply.state.pid)) has no screensaver: it does not list the capability screensaver", status: 1)
    }
case .layout:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let layout = reply.state.layout {
        var lines = [describe(layout: layout, span: reply.state.span, split: reply.state.testSplitDisplays)]
        for display in reply.state.displays {
            lines.append("display \(display.id) \"\(display.name)\"" + (display.wallpaper.map { ": \($0.title) [\($0.kind)]" } ?? ": no wallpaper"))
            if let place = describe(place: display) { lines.append(place) }
        }
        print(lines.map { LogText.sanitized($0, limit: 2000) }.joined(separator: "\n"))
    } else {
        fail("the agent (pid \(reply.state.pid)) has no layouts: it does not list the capability layout", status: 1)
    }
case .appRules:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let rules = reply.state.appRules {
        var lines = rules.isEmpty ? ["no application rules"] : rules.enumerated().map { index, rule in
            "\(index): \(rule.name) (\(rule.app)): \(rule.condition.rawValue) -> \(rule.action.rawValue)" + (rule.target.map { " \($0.summary)" } ?? "")
        }
        if let active = reply.state.activeAppRule {
            lines.append("holds now: rule \(active.index) on display(s) \(active.appliesTo.map(String.init).joined(separator: ", "))"
                + (active.loaded == false ? " (its target could not be shown: \(active.error ?? "?"))" : ""))
        } else if !rules.isEmpty {
            lines.append("holds now: none")
        }
        print(lines.map { LogText.sanitized($0, limit: 2000) }.joined(separator: "\n"))
    } else {
        fail("the agent (pid \(reply.state.pid)) has no application rules: it does not list the capability app-rules", status: 1)
    }
case .hotkeys:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if reply.state.capabilities?.contains(AgentCapability.hotkeys.rawValue) == true {
        let hotkeys = reply.state.hotkeys ?? []
        var lines = hotkeys.isEmpty ? ["no hot keys"] : hotkeys.map { key in
            "\(key.keys): \(key.action)" + (key.title.map { " \"\($0)\"" } ?? "") + (key.display.map { " on display \($0)" } ?? key.displayUUID.map { " on display \($0) (not attached)" } ?? "")
                + (key.registered ? "" : " (not registered: \(key.error ?? "?"))") + (key.presses > 0 ? ", pressed \(key.presses) time(s)" : "")
        }
        lines.append("registered by: " + (reply.state.hotkeyRegistrar == "system" ? "the system" : "a stand-in (this agent registers none with the system)"))
        print(lines.map { LogText.sanitized($0, limit: 2000) }.joined(separator: "\n"))
    } else {
        fail("the agent (pid \(reply.state.pid)) has no hot keys: it does not list the capability hotkeys", status: 1)
    }
case .profiles:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let profiles = reply.state.profiles {
        let lines = profiles.isEmpty ? ["no profiles"] : profiles.map {
            "\($0.name): layout \($0.layout), \($0.entries) wallpaper(s) or playlist(s) (\($0.origin == "catalogue" ? "the window's list" : "saved through the agent"))"
        }
        print(lines.map { LogText.sanitized($0, limit: 2000) }.joined(separator: "\n"))
    } else {
        fail("the agent (pid \(reply.state.pid)) has no profiles: it does not list the capability profiles", status: 1)
    }
case .capabilities:
    let (line, reply) = send(.status, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else if let capabilities = reply.state.capabilities {
        for name in capabilities { print(name) }
    } else {
        fail("the agent (pid \(reply.state.pid)) does not say what it can do: it is older than 0.3", status: 1)
    }
case .request(let request):
    let (line, reply) = send(request, timeout: invocation.effectiveTimeout)
    if invocation.rawJSON {
        print(line)
    } else {
        if let error = reply.error {
            let code = reply.code.map { " [\($0)]" } ?? ""
            FileHandle.standardError.write(Data("error\(code): \(LogText.sanitized(error, limit: 4000))\n".utf8))
        }
        if request == .audioPermission, reply.ok {
            print("audio permission: \(reply.state.audio?.permission ?? "unknown")")
        }
        print(describe(reply.state))
    }
    exit(reply.ok ? 0 : 1)
case .quit:
    let (_, reply) = send(.status, timeout: invocation.effectiveTimeout)
    let pid = reply.state.pid
    guard pid > 1 else { fail("the agent reported an unusable pid \(pid)", status: 1) }
    guard kill(pid, SIGTERM) == 0 else {
        fail("could not signal pid \(pid): \(String(cString: strerror(errno)))", status: 1)
    }
    // Wait until the process is gone, so the caller can rely on it.
    let deadline = Date().addingTimeInterval(10)
    while kill(pid, 0) == 0 {
        if Date() > deadline { fail("pid \(pid) did not exit within 10 s", status: 1) }
        usleep(50_000)
    }
    print("agent pid \(pid) has exited")
}
