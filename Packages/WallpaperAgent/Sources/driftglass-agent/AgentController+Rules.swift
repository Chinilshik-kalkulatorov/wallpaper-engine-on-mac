import AgentCore
import AgentRenderers
import AppKit
import CoreAudio

// Round 2 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 2): the playback
// rules (capability `playback-rules`), the request `restore`, and the menu's two lists
// (capability `catalogue`). The pure parts are in AgentCore (`PlaybackRules`, `RuleMuteLatch`,
// `AgentCatalogue`); this file reads the system and carries the outcome out.

/// Test hook `conditions`: what a test says holds on a display (or on every display, key 0).
struct TestConditions {
    private var values: [String: [CGDirectDisplayID: Bool]] = [:]
    var windowApp: Bool?

    mutating func set(_ name: String, _ value: Bool?, display: CGDirectDisplayID?) {
        if name == "windowApp" {
            windowApp = value
            return
        }
        if let display {
            values[name, default: [:]][display] = value
        } else {
            // For every display: what was said about single ones goes.
            values[name] = value.map { [0: $0] } ?? [:]
        }
    }

    func value(_ name: String, display: CGDirectDisplayID) -> Bool? {
        values[name]?[display] ?? values[name]?[0]
    }
}

extension AgentController {
    // MARK: Sources

    /// Observes what the rules look at: the application in front, and the window application
    /// starting and ending. Nothing is read until a rule needs it (`evaluatePlaybackRules`).
    func startPlaybackRules() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(applicationsChanged(_:)), name: name, object: nil)
        }
        if testHooks { log.write("TEST HOOK: the window application counts as open only when the hook conditions says so (windowApp)") }
        if !readsRealOtherAudio, AgentRules.otherAudioSupported {
            log.write("other programs' sound is not read by this agent (its run-time directory is not the application's own); "
                + "the rule whenOtherAudio follows the test hook only")
        }
        updateRuleSources()
        evaluatePlaybackRules(reason: "start")
    }

    func stopPlaybackRules() {
        ruleTimer?.invalidate()
        ruleTimer = nil
        otherAudioTimer?.invalidate()
        otherAudioTimer = nil
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performRuleLook), object: nil)
    }

    @objc func applicationsChanged(_ note: Notification) { scheduleRuleLook() }

    /// One look a moment after a burst of notifications (an application comes to the front, a
    /// Space changes): the window list has settled by then.
    func scheduleRuleLook() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performRuleLook), object: nil)
        perform(#selector(performRuleLook), with: nil, afterDelay: 0.4)
    }

    @objc func performRuleLook() {
        evaluatePlaybackRules(reason: "the applications or the Space changed")
    }

    /// Only the owner's own agent reads other programs' sound (the same rule as for the audio
    /// helper); every other agent takes the test hook's word.
    var readsRealOtherAudio: Bool {
        paths.isDefaultLocation || environment["DRIFTGLASS_OTHER_AUDIO_ALLOW_REAL"] == "1"
    }

    /// Starts or stops the look at other programs' sound with the rule `whenOtherAudio`: every
    /// 2 s while the rule is not `run`, never otherwise.
    func updateRuleSources() {
        let wanted = !isShuttingDown && (PlaybackRules.readsOtherAudio(rules) || AppRules.reads(appRules).audio) && readsRealOtherAudio
        if wanted, otherAudioTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookAtOtherAudio() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            otherAudioTimer = timer
            log.write("rules: looking at other programs' sound every 2 s (whenOtherAudio \(rules.whenOtherAudio.rawValue)"
                + (AppRules.reads(appRules).audio ? ", an application rule about sound" : "") + ")")
            lookAtOtherAudio()
        } else if !wanted, let timer = otherAudioTimer {
            timer.invalidate()
            otherAudioTimer = nil
            if otherAudioPlays || !playingApplications.isEmpty {
                otherAudioPlays = false
                playingApplications = []
                evaluatePlaybackRules(reason: "other programs' sound is no longer read")
            }
        }
    }

    private func lookAtOtherAudio() {
        guard let playing = OtherAudioReader.playing() else { return }
        var plays = false
        var applications: Set<String> = []
        if !playing.isEmpty {
            // The agent's own sound does not count: its own process (a video), its scene hosts,
            // the WebKit helpers of its pages, and the program's other processes (the audio
            // helper, the window application). All of them are told by their process id:
            // nothing but the three properties of probe 4b is read from Core Audio (review of
            // round 2: the bundle identifier of a process object was read too, which the probe
            // had never read).
            var own: Set<Int32> = [getpid()]
            for session in sessions.values { if let pid = session.hostPid { own.insert(pid) } }
            for session in screensaver?.sessions.values.map({ $0 }) ?? [] { if let pid = session.hostPid { own.insert(pid) } }
            if let helper = audioHub.status().helperPid { own.insert(helper) }
            let candidates = playing.filter { !own.contains($0) }
            if !candidates.isEmpty {
                for bundle in PlaybackRules.ownApplications {
                    for application in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
                        own.insert(application.processIdentifier)
                    }
                }
                for process in WebKitProcesses.current() { own.insert(process.pid) }
                plays = OtherAudioProbe.othersPlay(playing: candidates, own: own)
                // Round 3: which of the applications the rules name play (`playingaudio`).
                let others = candidates.filter { !own.contains($0) }
                if !others.isEmpty {
                    let named = Set(appRules.filter { $0.condition == .playingaudio }.map(\.app))
                    applications = ApplicationSound.playing(named: named, pids: others)
                }
            }
        }
        let applicationsChanged = applications != playingApplications
        playingApplications = applications
        guard plays != otherAudioPlays || applicationsChanged else { return }
        if plays != otherAudioPlays {
            otherAudioPlays = plays
            log.write("rules: another program \(plays ? "plays sound" : "no longer plays sound")")
        }
        if applicationsChanged {
            log.write("rules: applications of the rules that play sound: " + (applications.isEmpty ? "none" : applications.sorted().joined(separator: ", ")))
        }
        evaluatePlaybackRules(reason: "other programs' sound")
    }

    // MARK: Evaluation

    /// Reads what holds on every display and has the rules act on it: the reasons a rule gives,
    /// a stop, and the mute (which stays 5 s after its condition ended).
    func evaluatePlaybackRules(reason: String) {
        guard !isShuttingDown else { return }
        let open = testHooks ? (testConditions.windowApp ?? false)
            : !NSRunningApplication.runningApplications(withBundleIdentifier: PlaybackRules.windowApplication).isEmpty
        if open != windowAppOpen {
            windowAppOpen = open
            log.write("rules: the window application is \(open ? "open: no rule unloads a wallpaper meanwhile" : "closed")")
        }
        // A test agent that ignores the window's cover does not read the owner's screen either.
        // The list of windows is read only when a rule needs it now: for `whenFocused`, and for
        // `whenFullscreen` while a wallpaper window is covered. (A window that fills the display
        // counts as a full-screen application only then: the desktop is not shown in a
        // full-screen Space, while a see-through overlay of some tool leaves it uncovered and
        // must not hold the wallpaper.) Round 3: and for an application rule about the
        // application in front, the cover or the full screen.
        let ordered = sessions.values.sorted(by: { $0.displayID < $1.displayID })
        let ruleNeeds = AppRules.reads(appRules)
        let readsFocus = rules.whenFocused != .run && !ignoreOcclusion
        let readsFullscreen = rules.whenFullscreen != .run && !ignoreOcclusion && ordered.contains { $0.current != nil && $0.isOccluded }
        let readsAppWindows = ruleNeeds.windows && !ignoreOcclusion && !testHooks
        var windows: [ScreenWindow] = []
        var frontmost: String?
        if readsFocus || readsFullscreen || readsAppWindows { windows = DesktopWindows.onScreen() }
        if readsFocus || (readsAppWindows && ruleNeeds.frontmost) { frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        let now = clock.now().monotonic
        var pending: Double?
        var otherAudioAnywhere = false
        var observation = AppObservation()
        if !appRules.isEmpty {
            observation.running = testHooks ? (testApps.running ?? []) : (ruleNeeds.running ? Self.runningApplications() : [])
            observation.playingAudio = testHooks ? (testApps.playingAudio ?? []) : playingApplications
        }
        var conditionsByDisplay: [CGDirectDisplayID: DisplayConditions] = [:]
        for session in ordered {
            let id = session.displayID
            var conditions = DisplayConditions()
            conditions.covered = session.current != nil && session.isOccluded
            conditions.displayAsleep = session.policy.reasons.contains(.displayAsleep)
            let bounds = session.physicalIDs.map { CGDisplayBounds($0) }
            let own = Set(session.surface.windowNumbers)
            conditions.focused = testConditions.value("focused", display: id)
                ?? (readsFocus && bounds.contains { PlaybackRules.focused(frontmost: frontmost, windows: windows, displayBounds: $0) })
            conditions.fullscreen = testConditions.value("fullscreen", display: id)
                ?? (readsFullscreen && conditions.covered
                    && bounds.contains { PlaybackRules.fullscreen(windows: windows, displayBounds: $0, own: own) })
            conditions.otherAudio = testConditions.value("otherAudio", display: id) ?? otherAudioPlays
            otherAudioAnywhere = otherAudioAnywhere || conditions.otherAudio
            // While the screensaver shows this display's own wallpaper its window is above
            // everything: the application that was in front when it began is not what the
            // owner looks at, and must neither hold nor silence it.
            if session.raised != nil {
                conditions.focused = false
                conditions.fullscreen = false
            }
            conditionsByDisplay[id] = conditions
            // Round 3: what the application rules look at on this display.
            guard !appRules.isEmpty, session.raised == nil else { continue }
            if testHooks {
                observation.focused[id] = testApps.value(\.focused, display: id)
                observation.covered[id] = testApps.value(\.covered, display: id)
                observation.fullscreen[id] = testApps.value(\.fullscreen, display: id)
            } else if readsAppWindows {
                if let frontmost, bounds.contains(where: { AppRules.applicationsWithWindows(on: $0, windows: windows, own: own).contains(frontmost) }) {
                    observation.focused[id] = [frontmost]
                }
                if conditions.covered {
                    observation.covered[id] = bounds.reduce(into: Set<String>()) { $0.formUnion(AppRules.applicationsWithWindows(on: $1, windows: windows, own: own)) }
                    observation.fullscreen[id] = bounds.reduce(into: Set<String>()) { $0.formUnion(AppRules.applicationsFillingDisplay($1, windows: windows, own: own)) }
                }
            }
        }
        // Round 3 (capability `app-rules`): the first rule that holds overrides the lists on the
        // displays it acts on.
        let match = appRules.isEmpty ? nil : AppRules.match(appRules, observation: observation, displays: ordered.map(\.displayID))
        appRuleMatched(match, reason: reason)
        for session in ordered {
            let id = session.displayID
            let conditions = conditionsByDisplay[id] ?? DisplayConditions()
            let appRule = session.raised == nil ? match?.playback(on: id) : nil
            session.appRuleActs = appRule != nil
            session.appRuleWatchesCover = appRule == .stop && (match?.rule.condition == .covered || match?.rule.condition == .fullscreen)
            // 1.1.0 (contract rule 3): `pause-picture` holds only the picture of a wallpaper that
            // plays sound.
            let outcome = PlaybackRules.outcome(rules: rules, display: conditions, power: powerMonitor.state, windowAppOpen: open,
                                                appRule: appRule, audible: session.playsSound)
            var latch = ruleMutes[id] ?? RuleMuteLatch()
            let latched = latch.muted
            if let wait = latch.update(wanted: outcome.mutes, now: now) { pending = min(pending ?? wait, wait) }
            ruleMutes[id] = latch
            let state = PlaybackRuleState(conditions: conditions, outcome: outcome, muted: latch.muted)
            if state != session.playbackState {
                session.playbackState = state
                if !outcome.mutedBy.isEmpty || !outcome.stoppedBy.isEmpty || !outcome.stopHeldBack.isEmpty
                    || !outcome.pictureHeldBy.isEmpty || !outcome.holds.intersection(PlaybackRules.ownReasons).isEmpty {
                    log.write("display \(id): rules (\(reason)): holds \(outcome.holds.map(\.rawValue).sorted().joined(separator: ", ")); "
                        + "mutes \(outcome.mutedBy.joined(separator: ", ")); stops \(outcome.stoppedBy.joined(separator: ", "))"
                        + (outcome.stopHeldBack.isEmpty ? "" : "; stop held back while the window is open: \(outcome.stopHeldBack.joined(separator: ", "))")
                        + (outcome.pictureHeldBy.isEmpty ? "" : "; plays on for its sound (pause-picture): \(outcome.pictureHeldBy.joined(separator: ", "))"))
                }
            }
            session.applyRules(outcome)
            let silence = latch.muted || !rules.audioOutput
            if silence != session.ruleSilenced {
                let why = !rules.audioOutput ? "the rule audioOutput is off"
                    : (outcome.mutes ? outcome.mutedBy.joined(separator: ", ")
                        : (latched ? "5 s after the condition ended" : "the rule audioOutput is on again"))
                session.setRuleSilenced(silence, because: why)
            }
        }
        ruleMutes = ruleMutes.filter { sessions[$0.key] != nil }
        // The screensaver's own wallpaper (source item) is a wallpaper with sound like any
        // other (review of round 2: «Вывод звука» off left it playing its sound). Of the rules
        // only those that are not about what is in front of the desktop reach it: nothing
        // covers the screensaver, and no application is in front of it.
        let otherAudioMutes = AgentRules.otherAudioSupported && rules.whenOtherAudio == .mute
            && (otherAudioAnywhere || (ordered.isEmpty && (testConditions.value("otherAudio", display: 0) ?? otherAudioPlays)))
        if let wait = screensaverMute.update(wanted: otherAudioMutes, now: now) { pending = min(pending ?? wait, wait) }
        var silencing: [String] = []
        if !rules.audioOutput { silencing.append("audioOutput") }
        if screensaverMute.muted { silencing.append("whenOtherAudio") }
        if silencing != screensaverSilencedBy {
            screensaverSilencedBy = silencing
            let why = silencing.isEmpty ? "no rule silences the screensaver's wallpaper any more" : silencing.joined(separator: ", ")
            for session in (screensaver?.sessions.values.sorted { $0.displayID < $1.displayID }) ?? [] {
                session.setRuleSilenced(!silencing.isEmpty, because: why)
            }
        }
        // The sound comes back 5 s after the condition ended: looked at again then. A test's
        // clock moves only when the test says so (the hook `clock` looks again).
        ruleTimer?.invalidate()
        ruleTimer = nil
        if let pending, !clock.isManual {
            let timer = Timer(timeInterval: max(0.05, pending + 0.02), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.ruleTimer = nil
                    self?.evaluatePlaybackRules(reason: "a mute by rule ends")
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            ruleTimer = timer
        }
    }

    // MARK: restore

    /// The request `restore`: shows the saved wallpapers after a start that skipped them
    /// (`state.restoreSkipped`, the rule `safeMode`). Without a skipped restore it changes nothing.
    func restoreAfterSkip() -> Failure? {
        guard let reason = restoreSkipped else {
            log.write("restore: this start skipped no restore; nothing to do")
            return nil
        }
        restoreSkipped = nil
        log.write("restore: showing the saved wallpapers now (the start had skipped them: \(reason))")
        for session in sessions.values.sorted(by: { $0.displayID < $1.displayID }) {
            restore(on: session, atStart: true)
        }
        return nil
    }

    // MARK: Catalogue

    func catalogueState() -> CatalogueState {
        catalogueReader.refresh()
        return catalogueReader.state
    }

    /// A click on an entry of «Недавние обои» or «Сохраненные списки воспроизведения»: the
    /// wallpaper or the playlist is set on every display, as a request would.
    func applyCatalogueChoice(_ entry: CatalogueEntry) async -> Failure? {
        switch entry.choice {
        case .wallpaper(let item):
            return await perform(.set(path: item.path, display: nil, muted: item.muted, properties: item.properties,
                                      allowNetwork: item.allowNetwork, engine: item.engine, options: item.options,
                                      presetRoot: item.presetRoot))
        case .playlist(let spec):
            return await perform(.setPlaylist(playlist: spec, display: nil))
        }
    }
}

/// Which processes play sound, from Core Audio's process objects (probe 4b of step 0 (b)):
/// `kAudioHardwarePropertyProcessObjectList` and, of each object,
/// `kAudioProcessPropertyIsRunningOutput` and `kAudioProcessPropertyPID`: exactly properties the
/// probe read (it also read IsRunningInput and IsRunning, which nothing here needs). Properties
/// are read and nothing else: no tap, no aggregate device, no recording, no permission, no
/// prompt (NOTES.md, round 2, "Probe 4b").
enum OtherAudioReader {
    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    /// The process ids of the processes that run output now. Nil when the list could not be read.
    static func playing() -> [Int32]? {
        var list = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !objects.isEmpty else { return [] }
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &objects) == noErr else { return nil }
        var found: [Int32] = []
        for object in objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size) {
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = address(kAudioProcessPropertyIsRunningOutput)
            guard AudioObjectGetPropertyData(object, &runningAddress, 0, nil, &runningSize, &running) == noErr, running != 0 else { continue }
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = address(kAudioProcessPropertyPID)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr, pid > 0 else { continue }
            found.append(pid)
        }
        return found
    }
}
