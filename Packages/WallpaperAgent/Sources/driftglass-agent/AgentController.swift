import AgentCore
import AgentRenderers
import AppKit
import AudioCore

/// Owns the display sessions, the control socket, the system observers and the menu-bar item.
@MainActor
final class AgentController: NSObject, NSMenuDelegate {
    let options: AgentOptions
    let paths: RuntimePaths
    let log: FileLog
    let levelChoice: WindowLevelChoice
    let levelValue: Int
    let preparer: MediaPreparer
    let environment: [String: String]
    /// How long a scene is held without a picture before its host is ended.
    let sceneIdleSeconds: TimeInterval
    /// Most memory a scene host may use.
    let sceneMemoryLimit: UInt64
    /// Which runs ended how, for the restore guard.
    var runHistory = RunHistory()
    /// Why this start did not restore the saved wallpaper, when the guard decided so.
    var restoreSkipped: String?
    var windowTimer: Timer?

    var sessions: [CGDirectDisplayID: DisplaySession] = [:]
    /// Receives the lock, sleep and session events, so a display that appears later starts with them.
    var globalPolicy = PausePolicy()
    var persisted = PersistedState()
    var server: ControlSocketServer?
    var statusItem: NSStatusItem?
    var watchdog: Timer?
    /// Runs only while a renderer that wants the cursor is playing.
    var pointerTimer: Timer?
    /// The global monitor for the left mouse button; installed only while the rule `clicks` is
    /// on and a wallpaper that takes clicks is playing (`updateClickMonitor`).
    var clickMonitor: Any?
    /// 1.1.1: while the desktop icons are covered (the rule `hideIcons`) the wallpaper windows
    /// take the clicks themselves, and the global monitor sees none of them; this one does.
    var localClickMonitor: Any?
    /// What became of the presses so far (`state.clicks`).
    var clickCounts = ClickState()
    /// The display whose wallpaper took the press that is still down.
    weak var pressedSession: DisplaySession?
    /// Test hook (`click`, `pointer`): where the pointer counts as being, instead of where it
    /// is. A click that a test hands in is at a place the real pointer is not at, and the
    /// positions the timer reads would otherwise pull the wallpaper's pointer away from the
    /// click between its press and its release.
    var testPointer: NSPoint?
    /// Tail of the chain that runs `set` requests one after another.
    var setTail: Task<Void, Never>?
    /// What each display knew when a `set` (or a restore) arrived, by display id.
    typealias Tickets = [CGDirectDisplayID: PlaybackDirector.SetTicket]
    /// The `set` that is being prepared right now, so that a `stop` can withdraw it.
    var preparing: (task: Task<Failure?, Never>, tickets: Tickets)?
    var isShuttingDown = false

    /// Test hook: a suffix appended to the lock and unlock notification names, so the lock path can
    /// be exercised by posting a private notification instead of locking the owner's screen.
    let lockNotificationSuffix: String
    static let lockSuffixVariable = "DRIFTGLASS_TEST_LOCK_SUFFIX"
    /// Test hook: keep playing while the window is not visible, so playback can be exercised and
    /// measured while the owner works in a full-screen Space (where the desktop is never visible).
    let ignoreOcclusion: Bool
    static let ignoreOcclusionVariable = "DRIFTGLASS_TEST_IGNORE_OCCLUSION"
    /// Test hook: the `test-hook` request (clock, visibility, power, displays, menu, clicks).
    let testHooks: Bool
    static let testHooksVariable = "DRIFTGLASS_TEST_HOOKS"
    /// Test hook: the display's own sleep is not read, so that a test run does not depend on
    /// whether the owner's display happens to be asleep (it is, whenever he is away).
    let ignoreDisplaySleep: Bool
    static let ignoreDisplaySleepVariable = "DRIFTGLASS_TEST_IGNORE_DISPLAY_SLEEP"
    /// Test hook: what the global monitor of the mouse button reports (the owner's own clicks,
    /// while a test agent runs on his Mac) is dropped; only the test hook `click` presses. The
    /// monitor is still installed and reported (`clicks.monitoring`). Without it a full run
    /// counted the owner's four presses in his own windows in a test's exact counts (increment 9).
    let ignoreRealClicks: Bool
    static let ignoreRealClicksVariable = "DRIFTGLASS_TEST_IGNORE_REAL_CLICKS"
    /// Test hook: the wallpaper windows sit below the system's desktop picture, where the owner
    /// cannot see them; single-window captures still see their content.
    let hiddenWindows: Bool
    static let hiddenWindowVariable = "DRIFTGLASS_TEST_HIDDEN_WINDOW"
    /// How far below the desktop level the hidden windows sit: below the Dock's desktop picture
    /// window (desktop-1, NOTES.md, E3).
    static let hiddenLevelOffset = -2

    static let watchdogInterval: TimeInterval = 30
    /// How often the cursor position is read for a wallpaper that reacts to it.
    static let pointerInterval: TimeInterval = 1.0 / 30
    /// Before the rules existed, the share of the display's pixels scenes are drawn with came
    /// from this variable; when it is set it still overrides the rule `sceneScale` at start.
    static let sceneScaleVariable = "DRIFTGLASS_SCENE_SCALE"
    let sceneScaleOverride: Double?
    /// The rules in force (`set-rules`), saved with the state.
    var rules = AgentRules()
    /// Battery and Low Power Mode, for the power rules.
    let powerMonitor: PowerMonitor
    /// The clock of the playlists.
    let clock: PlaylistClock
    /// The playlist of each display that plays one.
    var playlists: [CGDirectDisplayID: PlaylistPlayer] = [:]
    /// Playlists of displays that went away during this run, by display UUID; they go on where
    /// they were when the display comes back.
    var parkedPlaylists: [String: PlaylistRunner] = [:]
    /// Displays a test took away with the hook `display-removed`; `reconcileScreens` leaves them out.
    var testDetachedDisplays: Set<CGDirectDisplayID> = []
    /// The application bundle the agent belongs to, when it runs from one.
    let appBundle: URL?
    /// How long a reply waits for the renderers to bring their status up to date.
    static let statusRefreshLimit: TimeInterval = 0.5
    /// Audio response (increment 6): demand, the source, the analysis, the web listeners.
    let audioHub: AudioHub
    /// The screensaver (increment 7), made at `start`.
    var screensaver: ScreensaverController?
    /// Increment 11, capability `snapshot`: the one snapshot (AgentController+Snapshot.swift).
    /// Held in memory: it does not outlive the agent.
    var heldSnapshot: WallpaperSnapshot?
    /// Displays a task is about to show their saved wallpaper on and that it has not reached
    /// through the chain of `set` requests yet, by session (`expectSavedShow`, for `takeSnapshot`).
    var awaitedShows: [ObjectIdentifier: Int] = [:]
    /// Increment 11, capability `steam-row`: runs the row helper at the start and after the
    /// Steam client has ended.
    let steamRow: SteamRowWatcher
    /// What the last click on the menu opened, or would have opened for a test.
    var lastMenuOpening: MenuOpening?
    /// Round 3: what the last `profile save` saved, for its reply.
    var lastSavedProfile: ProfileSpec?

    // Round 2 of 1.0.0 (AgentController+Rules.swift).
    /// Capability `playback-rules`: per display the latch of a mute by rule (5 s after its end).
    var ruleMutes: [CGDirectDisplayID: RuleMuteLatch] = [:]
    /// The same latch for the screensaver's own wallpaper (source item), which only the rule
    /// `whenOtherAudio` can mute, and the rules that silence that wallpaper now
    /// (`audioOutput`, `whenOtherAudio`).
    var screensaverMute = RuleMuteLatch()
    var screensaverSilencedBy: [String] = []
    /// Wakes the agent when a mute by rule is to be taken back.
    var ruleTimer: Timer?
    /// Looks at other programs' sound while the rule `whenOtherAudio` needs it.
    var otherAudioTimer: Timer?
    /// What the last look found.
    var otherAudioPlays = false
    /// Test hook `conditions`: what a test says holds, instead of what the system says. A value
    /// that is absent is read from the system (or, for an agent started with
    /// `DRIFTGLASS_TEST_IGNORE_OCCLUSION`, counts as false).
    var testConditions = TestConditions()
    /// True while the window application runs (read from the system; a test agent takes the hook's word).
    var windowAppOpen = false
    /// Capability `catalogue`: reads `<run-time>/agent-catalog.json` for the menu.
    lazy var catalogueReader = CatalogueReader(directory: paths.directory) { [log] text in log.write(text) }
    /// The login session the agent runs in (the playlist mode `logon`).
    lazy var loginSession = LoginSession.current(environment: environment)

    // Round 3 of 1.0.0 (AgentController+AppRules.swift, +Hotkeys.swift, +Profiles.swift).
    /// Capability `app-rules`: the application rules (saved), the one that holds now and its state.
    var appRules: [AppRule] = []
    var appRuleMatch: AppRuleMatch?
    var activeAppRule: ActiveAppRuleState?
    /// Test hook `apps`: what a test says of the applications, instead of what the system says.
    var testApps = TestApps()
    /// The applications one of whose processes plays sound, as the last look at Core Audio's
    /// process objects found (only read while a rule needs it).
    var playingApplications: Set<String> = []
    /// True until `start` has restored what was saved: a loading rule that ended while the agent
    /// was away gives the saved state back before the start shows it.
    var startingUp = true
    /// A loading rule that began to hold during the start (`loadDeferredRule`).
    var deferredRuleLoad: AppRuleMatch?
    /// Displays a loading rule that already held began to hold on during the start; its target is
    /// loaded on them at the end of the start (`loadDeferredRule`).
    var deferredRuleDisplays: [UInt32] = []
    /// How many requests of the owner have changed what shows (`noteOwnerChoice`). The give-back
    /// of a loading rule that ended compares it when its turn in the chain comes: a choice of the
    /// owner that was carried out in between stays.
    var ownerChoices = 0
    /// Capability `hotkeys`: what registers them, the hot keys, and what became of each.
    lazy var hotkeyRegistrar: any HotkeyRegistering = makeHotkeyRegistrar()
    var hotkeys: [HotkeySpec] = []
    var hotkeyResults: [HotkeyRegistration] = []
    /// What the last hot key that opens the window would have opened (a test's agent opens nothing).
    var lastHotkeyOpening: MenuOpening?

    // Increment 7, capability `layout` (AgentController+Layout.swift).
    /// How the displays share their wallpapers; saved.
    var layout = DisplayLayout.separate
    /// The displays as the agent sees them now (the real screens, or the parts of the split test
    /// hook), left to right, then top to bottom.
    var displays: [DisplayDescription] = []
    /// Test hook `DRIFTGLASS_TEST_SPLIT_DISPLAY`: the number of parts the real display counts as;
    /// nil without the hook. `test-displays` changes it.
    var splitCount: Int?
    /// True when the agent was started with the split hook (only then is `test-displays` taken).
    let splitHook: Bool
    /// The longest side a span is drawn at (`SpanGeometry.maximumSide`, or a test's smaller one).
    let spanMaximumSide: Int
    /// The changes of the displays acted on so far (`state.displayChanges`).
    var displayChanges = 0
    /// Notifications (and `test-displays` requests) since the last change was acted on.
    var pendingDisplayNotes = 0
    /// `test-displays` requests that wait for the change to be acted on.
    var displayChangeWaiters: [CheckedContinuation<Void, Never>] = []
    /// What a span that is laid out again is to show, from the change of the displays until a
    /// span has been given it (AgentController+Layout, `relayoutSpan`).
    var spanHandOver: SpanHandOver?
    /// The id of the session of the layout `span` (it is no display's: requests name the displays).
    static let spanID: CGDirectDisplayID = 0xFFFF_FFF0
    /// Screen changes are acted on after this much quiet (macOS sends several notifications).
    static let displayQuiet: TimeInterval = 0.5

    init(options: AgentOptions, paths: RuntimePaths, log: FileLog, environment: [String: String],
         sceneIdleSeconds: TimeInterval = SceneEngines.defaultIdleSeconds,
         sceneMemoryLimit: UInt64 = SceneEngines.defaultMemoryLimitBytes) {
        self.options = options
        self.paths = paths
        self.log = log
        self.environment = environment
        self.sceneIdleSeconds = sceneIdleSeconds
        self.sceneMemoryLimit = sceneMemoryLimit
        self.levelChoice = options.level
        let levels = DisplayInfo.desktopLevels()
        let hidden = environment[Self.hiddenWindowVariable] == "1"
        self.levelValue = hidden ? levels.desktop + Self.hiddenLevelOffset
            : options.level.level(desktop: levels.desktop, desktopIcon: levels.desktopIcon)
        let ffmpeg = RemuxCache.locateFFmpeg(environment: environment)
        var searched = RemuxCache.defaultFFmpegCandidates
        if let override = environment[RemuxCache.ffmpegVariable] { searched = [override] }
        let remuxer = Remuxer(cacheDirectory: paths.remuxCache, ffmpeg: ffmpeg, searchedPaths: searched,
                              timeout: TimeLimits.remux)
        self.preparer = MediaPreparer(remuxer: remuxer)
        if let text = environment[Self.sceneScaleVariable], let value = Double(text), value >= 0.5, value <= 1 {
            self.sceneScaleOverride = value
        } else {
            self.sceneScaleOverride = nil
        }
        self.lockNotificationSuffix = environment[Self.lockSuffixVariable] ?? ""
        self.ignoreOcclusion = environment[Self.ignoreOcclusionVariable] == "1"
        self.testHooks = environment[Self.testHooksVariable] == "1"
        self.ignoreDisplaySleep = environment[Self.ignoreDisplaySleepVariable] == "1"
        self.ignoreRealClicks = environment[Self.ignoreRealClicksVariable] == "1"
        self.hiddenWindows = hidden
        self.clock = PlaylistClock(manual: environment[PlaylistClock.testVariable] == "manual")
        self.powerMonitor = PowerMonitor(testValue: environment[PowerState.testVariable].flatMap(PowerState.parse(testValue:)))
        self.appBundle = AppBundleLocator.bundle(forAgentExecutable: Bundle.main.executableURL)
        // Only the owner's own agent runs the row helper against the real Steam (the same rule
        // as for the audio helper); a test agent takes a helper and a process list of the test.
        self.steamRow = SteamRowWatcher(plan: SteamRowHelper.plan(agentExecutable: Bundle.main.executableURL,
                                                                  defaultRuntime: paths.isDefaultLocation,
                                                                  testHooks: environment[Self.testHooksVariable] == "1",
                                                                  environment: environment), log: log)
        let split = SplitDisplays.count(environment: environment)
        self.splitCount = split
        self.splitHook = split != nil
        self.spanMaximumSide = hidden ? SpanGeometry.maximumSide(environment: environment) : SpanGeometry.maximumSide
        // The interlock: only the owner's own agent (the application's run-time folder, or
        // DRIFTGLASS_AUDIO_ALLOW_REAL=1 given deliberately) ever starts the audio helper; every
        // other agent takes a synthetic source or none.
        let audioSource = AudioInterlock.source(defaultRuntime: paths.isDefaultLocation, environment: environment)
        var helper: HelperController?
        if audioSource.kind == .system {
            helper = HelperController(files: AudioFiles.inRuntime(paths.directory), mayStart: true,
                                      application: AudioHelperLocator.application(appBundle: appBundle, environment: environment),
                                      agentPid: getpid(), launcher: WorkspaceHelperLauncher(), log: { log.write($0) })
        }
        self.audioHub = AudioHub(configuration: AudioHub.Configuration(source: audioSource.kind, synthetic: audioSource.synthetic,
                                                                       sourceError: audioSource.error, helper: helper,
                                                                       ring: AudioFiles.inRuntime(paths.directory).ring,
                                                                       log: { log.write($0) }))
        super.init()
        if let synthetic = audioSource.synthetic {
            log.write("TEST HOOK: audio response takes the synthetic source \(synthetic) (\(SyntheticAudioSpec.variable)); system sound is never touched")
        } else if let error = audioSource.error {
            log.write("audio: \(error); no source of sound")
        } else if audioSource.kind == .system {
            log.write("audio: system sound through the audio helper "
                + (helper?.application.map { "(\($0.path))" } ?? "(not found next to the agent: audio response cannot capture)")
                + (paths.isDefaultLocation ? "" : " (\(AudioInterlock.allowVariable)=1)"))
        } else {
            log.write("audio: this agent does not touch system sound (its run-time directory is not the application's own); no source of sound")
        }
        // An agent that was killed leaves its half-written copies and helper error files behind.
        let partials = remuxer.removeStaleLeftovers()
        let errorFiles = HelperProcess.removeStaleErrorFiles()
        if !partials.isEmpty || errorFiles > 0 {
            log.write("removed leftovers of an earlier agent: \(partials.count) partial remux file(s), \(errorFiles) helper error file(s)")
        }
        let hostArguments = SceneEngines.testArguments(environment: environment)
        if !hostArguments.isEmpty {
            log.write("TEST HOOK: every scene host is started with the extra arguments \(hostArguments.joined(separator: " "))")
        }
        for entry in SceneEngines.all {
            let own = SceneEngines.testArguments(environment: environment, engine: entry).dropFirst(hostArguments.count)
            if !own.isEmpty {
                log.write("TEST HOOK: every host of the scene engine \(entry.name) is also started with \(own.joined(separator: " "))")
            }
        }
        if let sceneScaleOverride {
            log.write("scenes are drawn with \(sceneScaleOverride) of the display's pixels (\(Self.sceneScaleVariable); it overrides the rule sceneScale at start)")
        }
        if hiddenWindows {
            log.write("TEST HOOK: the wallpaper windows sit at level \(levelValue) = desktop\(Self.hiddenLevelOffset), below the system's desktop picture, where nobody can see them")
        }
        if testHooks { log.write("TEST HOOK: the test-hook request is accepted (clock, visibility, power, displays, menu, clicks)") }
        if let split {
            log.write("TEST HOOK: the display counts as \(split) displays side by side (\(SplitDisplays.variable)); the request test-displays is accepted")
        } else if let text = environment[SplitDisplays.variable], !text.isEmpty {
            log.write("TEST HOOK: \(SplitDisplays.variable)=\(text) is ignored (it takes 2 to 4, and only together with \(Self.hiddenWindowVariable)=1)")
        }
        if spanMaximumSide != SpanGeometry.maximumSide {
            log.write("TEST HOOK: a span is drawn at most \(spanMaximumSide) pixels a side (\(SpanGeometry.maximumSideVariable))")
        }
        if ignoreDisplaySleep { log.write("TEST HOOK: the sleep of the display is ignored; playback continues while the display is asleep") }
        if ignoreRealClicks { log.write("TEST HOOK: presses and releases the mouse monitor reports are dropped; only the test hook click presses (\(Self.ignoreRealClicksVariable))") }
        if clock.isManual { log.write("TEST HOOK: the playlists read a clock that moves only when a test says so") }
        if powerMonitor.isFaked {
            log.write("TEST HOOK: the power state is faked (\(PowerState.testVariable)): on battery \(powerMonitor.state.onBattery), Low Power Mode \(powerMonitor.state.lowPowerMode)")
        }
        log.write("the agent belongs to " + (appBundle.map { "the application \($0.path)" } ?? "no application bundle (the menu entries that open the window are disabled)"))
        let engines = SceneEngines.states(environment: environment, agentExecutable: Bundle.main.executableURL,
                                          hostsDirectory: paths.sceneHosts)
        log.write("scene engines in order of preference: " + (engines.isEmpty ? "none" : engines.map {
            "\($0.name) (\($0.path ?? "no host executable found"))"
        }.joined(separator: ", ")))
        log.write("window level \(levelChoice.rawValue) = \(levelValue) (desktop \(levels.desktop), desktop icons \(levels.desktopIcon)); "
            + "ffmpeg: \(ffmpeg?.path ?? "not found"); VP9 hardware decode: \(MediaProbe.hardwareVP9)")
    }

    // MARK: Lifecycle

    func start() throws {
        // The saved state is always loaded, so that a later `set` or `stop` updates it instead of
        // replacing it; --no-restore only skips showing it. First, because the rules shape the
        // displays' sessions (and the rule `safeMode` the restore guard).
        let loaded = loadPersistedState()
        // 1.1.0 (contract rule 3): saved rules are moved once to the new defaults (another
        // application focused or covering the desktop: run; full screen: hold the picture, keep
        // the sound). The mark in the state makes it happen once.
        if persisted.soundRulesMigration == nil {
            let hadRules = persisted.rules != nil
            let changed = persisted.migrateSoundRules()
            if hadRules {
                log.write("rules: moved once to the defaults of 1.1.0 (sound wins over a covered desktop): "
                    + (changed.isEmpty ? "they were those already" : "changed \(changed.joined(separator: ", "))"))
                save()
            }
        }
        rules = persisted.rules ?? AgentRules()
        appRules = persisted.appRules ?? []
        if let sceneScaleOverride { rules.sceneScale = sceneScaleOverride }
        beginRun()
        log.write("rules: \(describe(rules))")
        layout = persisted.layout ?? .separate
        log.write("layout: \(layout.rawValue)")
        let screensaver = ScreensaverController(agent: self, environment: environment, hiddenWindows: hiddenWindows, hiddenLevel: levelValue,
                                                notificationSuffix: lockNotificationSuffix, log: log)
        self.screensaver = screensaver
        let session = DisplayInfo.sessionState()
        globalPolicy.handle(.sync(locked: lockNotificationSuffix.isEmpty ? session.locked : nil,
                                  displayAsleep: nil, sessionOnConsole: session.onConsole))
        powerMonitor.onChange = { [weak self] state in self?.powerChanged(state) }
        powerMonitor.start()
        let reasons = rules.powerReasons(powerMonitor.state)
        globalPolicy.handle(.power(battery: reasons.contains(.battery), lowPower: reasons.contains(.lowPower)))
        log.write("power: on battery \(powerMonitor.state.onBattery), Low Power Mode \(powerMonitor.state.lowPowerMode)")
        reconcileScreens(reason: "start")
        installObservers()
        screensaver.start(settings: persisted.screensaver)

        let server = ControlSocketServer(path: paths.socket.path) { [weak self] line in
            guard let self else { return "{\"ok\":false,\"error\":\"the agent is shutting down\",\"code\":\"busy\"}" }
            return await self.handle(line: line)
        }
        try server.start()
        self.server = server
        log.write("control socket listening at \(paths.socket.path)")

        audioHub.provider = { [weak self] in self?.audioConsumers() ?? [] }
        // Every scene host hears of the ring and of capture starting and stopping.
        audioHub.onFeedChange = { [weak self] feed in
            for session in self?.sessions.values.map({ $0 }) ?? [] { session.setAudioFeed(feed) }
            for session in self?.screensaver?.sessions.values.map({ $0 }) ?? [] { session.setAudioFeed(feed) }
        }
        audioHub.setRule(rules.audio)
        audioHub.setCapture(gain: rules.audioGain, threshold: rules.audioThreshold)
        audioHub.start()

        if options.statusItem { installStatusItem() }
        steamRow.start()
        if !appRules.isEmpty { log.write("application rules: \(appRules.count)") }
        startPlaybackRules()
        startHotkeys()

        watchdog = Timer.scheduledTimer(timeInterval: Self.watchdogInterval, target: self,
                                        selector: #selector(watchdogFired(_:)), userInfo: nil, repeats: true)
        watchdog?.tolerance = 10

        if !options.restore {
            log.write("not restoring the last wallpaper (--no-restore)")
        } else if let restoreSkipped {
            log.write("not restoring the last wallpaper: \(restoreSkipped)")
        } else if loaded {
            for session in sessions.values.sorted(by: { $0.displayID < $1.displayID }) {
                restore(on: session, atStart: true)
            }
        }
        startingUp = false
        loadDeferredRule()
    }

    // MARK: Restore guard

    /// Reads how the runs before this one ended, decides whether the saved wallpaper is restored
    /// (`RestoreGuard`), and writes this run down as started. It is marked as having outlived the
    /// window after `RestoreGuard.window` seconds and as ended cleanly by `shutdown`; a run that
    /// has neither mark ended abnormally within the window.
    func beginRun() {
        var history = RunHistory.load(from: paths.runs)
        // The rule `safeMode` («Защита от сбоев»): without it the saved wallpaper is always restored.
        if options.restore, rules.safeMode { restoreSkipped = RestoreGuard.reasonToSkip(history) }
        history.begin(pid: getpid(), restoreSkipped: restoreSkipped != nil)
        runHistory = history
        saveRuns()
        windowTimer = Timer.scheduledTimer(withTimeInterval: RestoreGuard.window, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isShuttingDown else { return }
                self.runHistory.markCurrent(pid: getpid(), outlivedWindow: true)
                self.saveRuns()
            }
        }
        windowTimer?.tolerance = 2
    }

    func saveRuns() {
        do {
            try runHistory.save(to: paths.runs)
        } catch {
            log.write("could not save the run history: \(error.localizedDescription)")
        }
    }

    /// `clean` is true for a requested stop (the quit request, SIGTERM, SIGINT, the menu) and
    /// false when the agent gives up because it could not start.
    func shutdown(clean: Bool = true) {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        windowTimer?.invalidate()
        windowTimer = nil
        if clean {
            runHistory.markCurrent(pid: getpid(), endedCleanly: true)
            saveRuns()
        }
        watchdog?.invalidate()
        watchdog = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        localClickMonitor = nil
        pressedSession = nil
        powerMonitor.stop()
        stopPlaybackRules()
        stopHotkeys()
        // A screensaver that shows goes at once: the owner gets his screen, keyboard and cursor back.
        screensaver?.shutdown()
        // The playlists' time seen so far is kept for the next run.
        let now = clock.now()
        for (id, player) in playlists {
            player.cancelTimer()
            if let session = sessions[id] {
                player.runner.schedule.observe(at: now, seen: false, timeZone: clock.timeZone)
                persisted.recordPlaylistState(player.runner, displayUUID: session.uuid)
            }
        }
        if !playlists.isEmpty { save() }
        playlists.removeAll()
        server?.stop()
        server = nil
        HelperProcess.terminateAll()
        steamRow.stop()
        // The source stops; the audio helper is told to end (it watches this process too).
        audioHub.shutdown()
        for session in sessions.values { session.shutdown() }
        sessions.removeAll()
        // The renderers asked their hosts to end in tasks that will not run any more: this
        // process is about to exit. A host leaves by itself when its input closes; one that
        // hangs and ignores that is killed here, so that it does not stay behind as an orphan.
        let killed = SceneRenderer.endAllHosts()
        if killed > 0 { log.write("\(killed) scene host(s) did not end when asked and were killed") }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        log.write("agent stopped")
    }

    /// Returns false when there is nothing usable to restore.
    func loadPersistedState() -> Bool {
        do {
            persisted = try PersistedState.load(from: paths.state)
            return true
        } catch CocoaError.fileReadNoSuchFile {
            log.write("no saved wallpaper to restore")
            return false
        } catch {
            log.write("saved state is unreadable and is ignored: \(error.localizedDescription)")
            return false
        }
    }

    /// `atStart`: the restore of a start of the agent (or of the request `restore` after a
    /// start that skipped it): a playlist with `beginFirst` begins with its first item, and one
    /// of the mode `logon` steps once in a new login session.
    func restore(on session: DisplaySession, atStart: Bool = false) {
        guard let entry = persisted.entry(forDisplayUUID: session.uuid) else { return }
        if let runner = entry.playlist {
            log.write("display \(session.displayID): restoring the playlist \"\(runner.spec.name)\" at item \(runner.current)")
            resumePlaylist(runner, on: session, atStart: atStart)
            return
        }
        guard let path = entry.path else { return }
        let display = session.displayID
        log.write("display \(display): restoring \(path)")
        // A restore is not a wish of the owner: it does not end a pause request.
        let tickets: Tickets = [display: session.ticket(userRequest: false)]
        // Until this has been through the chain the display counts as showing the wallpaper.
        expectSavedShow(on: session)
        Task {
            let wanted = SetWish(path: path, muted: entry.muted, properties: entry.properties ?? [:],
                                 allowNetwork: entry.allowNetwork ?? false, engine: entry.engine ?? SceneEngines.automatic,
                                 options: entry.options ?? OptionChanges(), restoring: true, presetRoot: entry.presetRoot)
            let error = await self.serialized(tickets: tickets) {
                // A display that appeared as a screensaver ended (it ends at a change of the
                // displays): its scene hosts go first.
                await self.screensaver?.waitUntilEnded()
                return await self.setWallpaper(wanted, display: display, tickets: tickets)
            }
            self.savedShowDone(on: session)
            if let error { self.log.write("display \(display): restore failed: \(error.message)") }
        }
    }

    // MARK: Displays

    /// Creates the sessions the layout needs for the displays there are now, drops those of
    /// displays that are gone, and repairs the windows of those that stay (AgentController+Layout).
    func reconcileScreens(reason: String) {
        let before = displays
        displays = describeDisplays()
        // Any difference counts: a display, its place, its backing scale or its panel's pixels.
        let changed = before != displays
        if changed, reason != "start" {
            log.write("displays: " + (displays.isEmpty ? "none" : displays.map { "\($0.id) \"\($0.name)\" \(Int($0.frame.width))x\(Int($0.frame.height)) at \(Int($0.frame.x)),\(Int($0.frame.y))" }
                .joined(separator: "; ")))
        }
        // A display came or went while the screensaver showed: it ends now, before anything of the
        // new arrangement is loaded (its scene hosts are waited for there: `relayoutSpan`).
        if changed, reason != "start" { screensaver?.displaysChanged() }
        switch layout {
        case .span:
            for id in sessions.keys where id != Self.spanID { removeSession(id) }
            // Laid out again when anything the span is drawn with changed: the displays, their
            // places, and also a backing scale or the panel's pixels behind the same frame (a
            // display switched between a HiDPI mode and a plain one of the same size).
            if let span = sessions[Self.spanID], span.panes == displays {
                span.reassert(reason: reason)
            } else {
                relayoutSpan(reason: reason)
            }
        case .separate, .clone:
            if sessions[Self.spanID] != nil { removeSession(Self.spanID) }
            for display in displays {
                if let existing = sessions[display.id] {
                    existing.update(display: display)
                    existing.reassert(reason: reason)
                } else {
                    addSession(display: display, reason: reason)
                }
            }
            let seen = Set(displays.map(\.id))
            for id in sessions.keys where !seen.contains(id) {
                removeSession(id)
            }
        }
        updateSilencing()
        updatePointerForwarding()
        evaluatePlaybackRules(reason: reason)
    }

    /// The callbacks every session of the agent's own displays gets.
    func configure(_ session: DisplaySession) {
        session.setQuality(rules.quality)
        session.setIconCover(iconCoverLevel)
        session.onPlaybackChange = { [weak self] in self?.updatePointerForwarding() }
        session.setAudioFeed(audioHub.feed)
        session.onSeenChange = { [weak self, weak session] seen in
            guard let self, let session else { return }
            self.seenChanged(on: session, seen: seen)
        }
        session.onWallpaperLost = { [weak self, weak session] key, failure in
            guard let self, let session else { return }
            self.wallpaperLost(on: session, key: key, failure: failure)
        }
        // 1.1.0: `pause-picture` keeps a wallpaper with sound playing and holds one without.
        session.onSoundChange = { [weak self] in
            self?.evaluatePlaybackRules(reason: "a wallpaper began or ended to play sound")
        }
    }

    /// A session for one display, with nothing shown yet.
    func makeDisplaySession(_ display: DisplayDescription) -> DisplaySession {
        var reasons = globalPolicy.globalReasons
        if !ignoreDisplaySleep, DisplayInfo.isAsleep(display.physicalID) { reasons.insert(.displayAsleep) }
        let session = DisplaySession(display: display, level: levelValue, frameRate: rules.fps,
                                     sceneScale: rules.effectiveSceneScale, coverAction: rules.whenCovered,
                                     initialReasons: reasons, ignoreOcclusion: ignoreOcclusion,
                                     log: log, makeRenderer: rendererFactory())
        configure(session)
        let state = session.state()
        log.write("display \(display.id) \"\(state.name)\": \(state.pointWidth)x\(state.pointHeight) pt, backing scale \(display.backingScale), "
            + "layer scale \(String(format: "%.4f", state.layerScale)) = \(state.layerPixelWidth)x\(state.layerPixelHeight) px, window \(state.windowNumber.map(String.init) ?? "none")"
            + (display.main ? ", main" : "") + (display.builtin ? ", built-in" : "")
            + (SplitDisplays.isPart(display.id) ? " (a part of the split test hook, uuid \(display.uuid ?? "?"))" : ""))
        return session
    }

    /// A display that appeared (or every display at start). In `clone` it gets what the other
    /// displays show once the requests under way are done (`showCloneCopy`); otherwise a display
    /// that went away during this run and comes back goes on with its playlist where it was, or
    /// shows what is saved for it (not at start: `start` restores after the guard has spoken).
    func addSession(display: DisplayDescription, reason: String) {
        let session = makeDisplaySession(display)
        sessions[display.id] = session
        guard reason != "start" else { return }
        if layout == .clone {
            // The layout's wallpaper, whatever --no-restore says when the other displays show it;
            // decided in the chain of `set` requests (AgentController+Layout).
            showCloneCopy(on: session)
        } else if let uuid = session.uuid, let runner = parkedPlaylists.removeValue(forKey: uuid) {
            log.write("display \(display.id) came back: its playlist \"\(runner.spec.name)\" goes on at item \(runner.current)")
            resumePlaylist(runner, on: session)
        } else if options.restore, restoreSkipped == nil {
            restore(on: session)
        }
    }

    /// A display that went away. Its playlist is kept for this run (and in the saved state) with
    /// the time seen so far; it does not count while the display is gone.
    func removeSession(_ id: CGDirectDisplayID) {
        guard let session = sessions[id] else { return }
        log.write("display \(id): removed")
        if let player = playlists.removeValue(forKey: id) {
            player.cancelTimer()
            player.runner.schedule.observe(at: clock.now(), seen: false, timeZone: clock.timeZone)
            if let uuid = session.uuid, layout != .span {
                parkedPlaylists[uuid] = player.runner
                persisted.recordPlaylistState(player.runner, displayUUID: uuid)
                save()
            }
        }
        session.shutdown()
        sessions[id] = nil
        screensaver?.displaysChanged()
        Self.letClosedWindowsGo()
    }

    /// Review of increment 7: code that runs in tasks on the main actor leaves what AppKit
    /// autoreleases in the pool of the event loop, and `NSApplication` empties that pool only when
    /// an event arrives. The agent gets few (its windows take no input, a test agent has no
    /// menu-bar item), so closed windows, with their place in the window server, their layers and
    /// the sessions that held them, stayed until the next event: after a screensaver had ended,
    /// until the next one opened its windows. After windows are closed for good, one event of the
    /// kind `applicationDefined` is put into the agent's own event queue, which empties the pool.
    /// It is no input event, goes to no other application and to no window, and AppKit does
    /// nothing with it.
    static func letClosedWindowsGo() {
        guard let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                             subtype: closedWindowsEventSubtype, data1: 0, data2: 0) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// The subtype of the event of `letClosedWindowsGo`.
    static let closedWindowsEventSubtype: Int16 = 0x4447

    // MARK: Renderers

    /// What a display session makes its renderers with (the displays' own, and the screensaver's).
    func rendererFactory() -> DisplaySession.RendererFactory {
        { [weak self] wallpaper, target in
            AgentController.makeRenderer(for: wallpaper, target: target, paths: self?.paths, log: self?.log,
                                         recall: { key, modified, hosts in
                                             self?.persisted.sceneOutcome(itemKey: key, sceneModified: modified, hosts: hosts)
                                         },
                                         remember: { key, outcome in self?.remember(outcome, itemKey: key) })
        }
    }

    /// The one place that decides which renderer shows a wallpaper.
    /// `target` carries the display's point size, its capped pixel size and scale, and the
    /// frame-rate cap; a scene renderer hands all of them to its host.
    static func makeRenderer(for wallpaper: ShownWallpaper, target: RenderTarget, paths: RuntimePaths?,
                                     log: FileLog?,
                                     recall: @MainActor (String, Double, [String: String]) -> SceneEngineOutcome?,
                                     remember: @escaping @MainActor @Sendable (String, SceneEngineOutcome) -> Void) -> any WallpaperRenderer {
        // The options in force: what the owner set, and the defaults (the frame rate of the rules).
        let options = wallpaper.optionChanges.resolved(defaultFPS: target.frameRate)
        switch wallpaper.content {
        case .video(let media):
            // The colour tables of the image filter are in the Wallpaper Engine base files.
            let assets = paths.flatMap { try? SceneEngines.locateAssets(environment: ProcessInfo.processInfo.environment,
                                                                        libraryAssets: $0.baseAssets).get() }
            // (`silenced`: a rule or the layout silences it; a player is muted and unmuted while it plays.)
            return VideoRenderer(media: media, muted: wallpaper.muted || wallpaper.silenced, target: target, options: options, assets: assets)
        case .web(let identity):
            let item = wallpaper.item
            let rules = paths?.webRules ?? FileManager.default.temporaryDirectory.appendingPathComponent("driftglass-rules", isDirectory: true)
            func page(_ target: RenderTarget, muted: Bool) -> WebRenderer {
                var configuration = WebRenderer.Configuration(folder: item.folder ?? item.payload.deletingLastPathComponent(),
                                                              entry: item.payload, identity: identity, rulesDirectory: rules)
                configuration.allowNetwork = wallpaper.allowNetwork
                configuration.presetRoot = wallpaper.presetRoot
                configuration.directories = wallpaper.properties.directoryAddresses
                // Round 3 of 1.0.0: the files and folders the owner chose, and «Сбросить».
                configuration.userFiles = wallpaper.properties.userFiles
                configuration.clearStorage = wallpaper.clearStorage
                configuration.muted = muted
                // A page is silenced apart from its sound switch, and goes on when the silence ends.
                configuration.silenced = wallpaper.silenced
                configuration.frameRate = target.frameRate
                configuration.size = target.pointSize
                configuration.storeIndex = paths?.webStoreIndex
                configuration.options = options
                configuration.properties = wallpaper.properties.payload()
                if let log { configuration.log = { log.write($0) } }
                return WebRenderer(configuration: configuration)
            }
            // Increment 7, the layout `span`: a page is not stretched; each display gets its own.
            if target.panes.count > 1 {
                return SpanWebRenderer(target: target, muted: wallpaper.muted) { _, paneTarget, muted in page(paneTarget, muted: muted) }
            }
            return page(target, muted: wallpaper.muted)
        case .image(let file):
            // Round 3 of 1.0.0: a still picture, with the colour tables of the base files for
            // the image filter, as for a video.
            let assets = paths.flatMap { try? SceneEngines.locateAssets(environment: ProcessInfo.processInfo.environment,
                                                                        libraryAssets: $0.baseAssets).get() }
            return ImageRenderer(file: file, target: target, options: options, assets: assets)
        case .scene(var plan):
            let item = wallpaper.item
            let itemKey = plan.candidates[0].itemKey
            // A plan that was made before its engines were compared (the wallpaper a session
            // keeps for a rebuild) takes the comparison that has been made since, when it is
            // about the engine the plan starts with: a rebuild compares nothing again and the
            // status keeps saying what the other engine reported.
            if plan.isAutomatic, plan.remembered == nil, let outcome = recall(itemKey, plan.sceneModified, plan.hosts),
               outcome.engine == plan.candidates[0].engine {
                plan.remembered = outcome
            }
            var configuration = SceneRenderer.Configuration(item: item.folder ?? item.payload.deletingLastPathComponent(),
                                                            plan: plan, target: target)
            // (`silenced`: a rule or the layout silences it; a scene host takes the switch while it runs.)
            configuration.muted = wallpaper.muted || wallpaper.silenced
            configuration.options = options
            // An outcome is remembered together with the hosts it was found with.
            let hosts = plan.hosts
            configuration.onOutcome = { outcome in
                var outcome = outcome
                outcome.hosts = hosts
                remember(itemKey, outcome)
            }
            configuration.properties = wallpaper.properties.payload()
            // What a host writes to its standard error it also sends as log events, which go
            // into the agent's log (the first lines of each host).
            configuration.hostStandardError = URL(fileURLWithPath: "/dev/null")
            if let log { configuration.log = { log.write($0) } }
            return SceneRenderer(configuration: configuration)
        }
    }

    // MARK: Pointer

    /// Web and scene wallpapers react to the cursor. Its position is read with `NSEvent.mouseLocation`, which
    /// needs no permission and takes nothing away from other applications, and only while such a
    /// wallpaper is playing (so never while the desktop is covered).
    func updatePointerForwarding() {
        let wanted = !isShuttingDown && sessions.values.contains { $0.wantsPointer }
        if wanted, pointerTimer == nil {
            let timer = Timer.scheduledTimer(timeInterval: Self.pointerInterval, target: self,
                                             selector: #selector(pointerTimerFired(_:)), userInfo: nil, repeats: true)
            timer.tolerance = Self.pointerInterval / 2
            pointerTimer = timer
        } else if !wanted, let timer = pointerTimer {
            timer.invalidate()
            pointerTimer = nil
        }
        updateClickMonitor()
        audioHub.refresh()
    }

    // MARK: Audio response

    /// The displays as audio response needs them: who asks for sound, whose page listens.
    func audioConsumers() -> [AudioHub.Consumer] {
        let all = sessions.values.sorted { $0.displayID < $1.displayID }
            + (screensaver?.sessions.values.sorted { $0.displayID < $1.displayID } ?? [])
        return all.map { session in
            AudioHub.Consumer(display: session.displayID, asking: session.asksForAudio, listener: session.audioListener,
                              hostPid: session.hostPid)
        }
    }

    // MARK: Clicks

    /// Clicks on the desktop go to a wallpaper that takes them (a web page, a scene whose host
    /// lists `buttons`): docs/02-architecture.md, "Clicks on the desktop". The left mouse button
    /// is watched with a global event monitor, which gets copies of the events that go to other
    /// applications, needs no permission for mouse events and takes nothing away from anybody.
    /// It exists only while the rule `clicks` is on and such a wallpaper is playing, so never
    /// while the desktop is covered, the screen is locked or the wallpaper is a video.
    func updateClickMonitor() {
        let wanted = !isShuttingDown && rules.clicks && sessions.values.contains { $0.takesClicks }
        if wanted, clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                let down = event.type == .leftMouseDown
                // What the event itself says, for the log only (see `ClickSource`).
                let window = event.windowNumber
                let said = event.locationInWindow
                MainActor.assumeIsolated {
                    // Where the pointer is, as for its position (`pointerTimerFired`): the handler
                    // runs on the main thread a moment after the button moved.
                    guard let self else { return }
                    self.mouseButton(down: down, atScreenLocation: self.pointerLocation,
                                     source: .monitor(eventWindow: window, eventLocation: said))
                }
            }
            log.write(clickMonitor != nil ? "clicks: watching the left mouse button (a wallpaper that takes clicks is playing)"
                : "clicks: the monitor for the mouse button could not be installed")
        } else if !wanted, let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
            log.write("clicks: no longer watching the mouse button ("
                + (rules.clicks ? "no wallpaper that takes clicks is playing" : "the rule clicks is off") + ")")
        }
        // 1.1.1: the clicks on the wallpaper windows themselves, while they cover the icons.
        let wantedLocal = wanted && iconCoverLevel != nil
        if wantedLocal, localClickMonitor == nil {
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                let down = event.type == .leftMouseDown
                let window = event.windowNumber
                let said = event.locationInWindow
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.mouseButton(down: down, atScreenLocation: NSEvent.mouseLocation,
                                     source: .monitor(eventWindow: window, eventLocation: said))
                }
                return event
            }
        } else if !wantedLocal, let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
        // A press whose wallpaper stopped playing gets no release any more.
        if let pressed = pressedSession, !wanted || !pressed.takesClicks { endPress(.cancel, atScreenLocation: pointerLocation) }
    }

    // MARK: Desktop icons (1.1.1)

    /// The level just above the Finder's desktop icons while the rule `hideIcons` is on, nil
    /// otherwise (and always for windows a test hides below the desktop picture). Every window of
    /// an application stays above it; the Finder and its settings are not touched.
    var iconCoverLevel: Int? {
        guard rules.hideIcons, !hiddenWindows else { return nil }
        return Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
    }

    /// Puts every wallpaper window at the level the rule `hideIcons` asks for now.
    func applyIconCover() {
        let level = iconCoverLevel
        for session in sessions.values.sorted(by: { $0.displayID < $1.displayID }) { session.setIconCover(level) }
        log.write(level == nil ? "desktop icons: shown (the wallpaper is behind them)"
            : "desktop icons: covered by the wallpaper (level \(level!)); the Finder is not touched")
    }

    /// Where a press or a release came from.
    enum ClickSource {
        /// The global monitor. `eventWindow` and `eventLocation` are the window number and the
        /// location the event itself carried. They are written into the log line of a forwarded
        /// press and decide nothing: what a copy of another application's event carries in
        /// these fields was never seen on this Mac (no real click has been looked at yet), while
        /// the pointer's position and the window server's hit-test are known quantities.
        case monitor(eventWindow: Int, eventLocation: NSPoint)
        /// The test hook `click`. `desktop` is what the test says the press landed on (true: the
        /// desktop; false: a window); nil lets the window list decide, as for the monitor.
        case hook(desktop: Bool?)
    }

    /// The left mouse button went down or came up at `location` (screen coordinates, origin
    /// bottom left). A press is forwarded when it landed on the desktop (`DesktopClicks.decide`)
    /// of a display whose wallpaper takes clicks; a release, when its press was.
    func mouseButton(down: Bool, atScreenLocation location: NSPoint, source: ClickSource) {
        guard !isShuttingDown else { return }
        if ignoreRealClicks, case .monitor = source { return }
        guard down else {
            endPress(.up, atScreenLocation: location)
            return
        }
        // With the rule off there is no monitor; an event that was already on its way is dropped.
        guard rules.clicks else { return }
        clickCounts.presses += 1
        if case .hook = source { clickCounts.hookPresses += 1 }
        // A release that never arrived: the press before this one ends first.
        endPress(.cancel, atScreenLocation: location)
        let place = "\(Int(location.x.rounded())),\(Int(location.y.rounded()))"
        let decision: ClickDecision
        let seen: String
        if case .hook(let desktop?) = source {
            if desktop, let session = sessions.values.first(where: { $0.takesClicks && $0.display.frame.rect.contains(location) }),
               let number = session.surface.windowNumber {
                decision = .forward(window: number, because: .finderDesktop)
            } else {
                decision = .ignore(desktop ? .noWallpaper : .window)
            }
            seen = "the test hook said it was \(desktop ? "the desktop" : "a window")"
        } else {
            let windows = DesktopWindows.onScreen()
            let hit = DesktopWindows.hit(atScreenLocation: location)
            let own = Set(sessions.values.filter { $0.takesClicks }.flatMap { $0.surface.windowNumbers })
            decision = DesktopClicks.decide(point: DesktopClicks.flipped(location, mainDisplayHeight: DesktopWindows.mainDisplayHeight),
                                            windows: windows, wallpaperWindows: own, hit: hit, levels: DesktopWindows.levels)
            var text = hit.map { number in
                windows.first { $0.number == number }.map { "a mouse-down there goes to window \(number) at level \($0.layer)" }
                    ?? "a mouse-down there goes to window \(number), which is not in the list of windows on screen"
            } ?? "no window takes a mouse-down there"
            if case .monitor(let eventWindow, let eventLocation) = source {
                text += "; the event itself named window \(eventWindow) and the place \(Int(eventLocation.x.rounded())),\(Int(eventLocation.y.rounded()))"
            }
            seen = text
        }
        func ignore(_ reason: ClickIgnored) {
            clickCounts.ignored += 1
            clickCounts.lastIgnored = reason.rawValue
            // Presses elsewhere are counted and not written down one by one (the log would fill
            // with the owner's clicks in his applications); the test hook's are.
            if case .hook = source { log.write("click: press at \(place) not forwarded [\(reason.rawValue)] (\(seen))") }
        }
        switch decision {
        case .ignore(let reason):
            ignore(reason)
        case .forward(let number, let because):
            guard let session = sessions.values.first(where: { $0.surface.windowNumbers.contains(number) }) else {
                ignore(.noWallpaper)
                return
            }
            guard session.pointerButton(.down, atScreenLocation: location) else {
                ignore(.notReady)
                log.write("click: press on the desktop at \(place) on display \(session.displayID) [\(because.rawValue)]: the \(session.wallpaperKind) "
                    + "wallpaper could not take it now (not ready, or the place is beside its picture)")
                return
            }
            clickCounts.forwarded += 1
            pressedSession = session
            log.write("click: press at \(place) on display \(session.displayID) [\(because.rawValue)] forwarded to the \(session.wallpaperKind) wallpaper (\(seen))")
        }
    }

    /// Ends the press that is down: its release (`up`, which makes it a click) or its
    /// cancellation goes to the wallpaper that took the press.
    func endPress(_ phase: PointerButtonPhase, atScreenLocation location: NSPoint) {
        guard let session = pressedSession else { return }
        pressedSession = nil
        let told = session.pointerButton(phase, atScreenLocation: location)
        let place = "\(Int(location.x.rounded())),\(Int(location.y.rounded()))"
        if phase == .up {
            // Whether it became a click is the wallpaper's to say (`clickEvents`): a page
            // answers a moment later, and gets no `click` when it removed what was pressed.
            log.write("click: release at \(place) on display \(session.displayID) "
                + (told ? "forwarded to the \(session.wallpaperKind) wallpaper"
                    : "not forwarded: the wallpaper that took the press is gone, has failed or was loaded again"))
        } else {
            log.write("click: the press on display \(session.displayID) ended without a release for the wallpaper (it stopped playing, or another press came)")
        }
    }

    /// Where the pointer is, in screen coordinates (or where a test says it is).
    var pointerLocation: NSPoint { testPointer ?? NSEvent.mouseLocation }

    @objc func pointerTimerFired(_ timer: Timer) {
        let location = pointerLocation
        var anyone = false
        for session in sessions.values where session.wantsPointer {
            anyone = true
            session.pointerMoved(toScreenLocation: location)
        }
        // A wallpaper can stop taking the pointer or clicks without telling anybody (its
        // renderer failed): the timer and the monitor follow within one tick.
        if !anyone { updatePointerForwarding() } else { updateClickMonitor() }
    }

    /// The sessions a request for `display` reaches: that display's (in `span` the session of the
    /// span, whichever of its displays is named), or every session.
    func targets(_ display: UInt32?) -> [DisplaySession] {
        if let display {
            if let session = sessions[display] { return [session] }
            if let span = sessions[Self.spanID], span.panes.contains(where: { $0.id == display }) { return [span] }
            return []
        }
        return sessions.values.sorted { $0.displayID < $1.displayID }
    }

    func unknownDisplay(_ display: UInt32?) -> Failure {
        let known = displays.map(\.id).sorted().map(String.init).joined(separator: ", ")
        if let display { return Failure(.noDisplay, "unknown display id \(display) (known: \(known))") }
        return Failure(.noDisplay, "no display is attached")
    }

    // MARK: System observers

    func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(activeSpaceChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(systemWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(systemDidWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensDidSleep(_:)), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensDidWake(_:)), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionResigned(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionBecameActive(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        let local = NotificationCenter.default
        local.addObserver(self, selector: #selector(screenParametersChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        local.addObserver(self, selector: #selector(occlusionChanged(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: nil)

        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenLocked(_:)),
                                name: Notification.Name("com.apple.screenIsLocked" + lockNotificationSuffix), object: nil)
        distributed.addObserver(self, selector: #selector(screenUnlocked(_:)),
                                name: Notification.Name("com.apple.screenIsUnlocked" + lockNotificationSuffix), object: nil)
        if ignoreOcclusion {
            log.write("TEST HOOK: window occlusion is ignored; playback continues while the desktop is covered")
        }
        if !lockNotificationSuffix.isEmpty {
            log.write("TEST HOOK: lock notifications are observed with suffix \"\(lockNotificationSuffix)\"; the real screen lock is ignored")
        }
        // A daily playlist time is worked out again when the clock or the time zone is set.
        local.addObserver(self, selector: #selector(clockChanged(_:)), name: .NSSystemClockDidChange, object: nil)
        local.addObserver(self, selector: #selector(clockChanged(_:)), name: .NSSystemTimeZoneDidChange, object: nil)
    }

    @objc func clockChanged(_ note: Notification) {
        log.write("the system clock or time zone changed")
        evaluatePlaylists(reason: "clock change")
    }

    func broadcast(_ event: PolicyEvent) {
        globalPolicy.handle(event)
        for session in sessions.values { session.apply(event) }
        // Lock, sleep and another session end the screensaver; its own sessions hear every event.
        screensaver?.policyEvent(event)
        // A rule with the action `stop` follows the display's sleep and the power state.
        evaluatePlaybackRules(reason: "\(event)")
    }

    @objc func activeSpaceChanged(_ note: Notification) {
        scheduleReassert(after: 0.35, reason: "Space change")
        scheduleRuleLook()
    }

    @objc func systemWillSleep(_ note: Notification) {
        log.write("system will sleep")
        broadcast(.systemWillSleep)
    }

    @objc func systemDidWake(_ note: Notification) {
        log.write("system did wake")
        broadcast(.systemDidWake)
        scheduleReassert(after: 0.5, reason: "wake")
        evaluatePlaylists(reason: "wake")
    }

    @objc func screensDidSleep(_ note: Notification) {
        log.write("screens did sleep" + (ignoreDisplaySleep ? " (ignored: test hook)" : ""))
        if !ignoreDisplaySleep { broadcast(.displaysDidSleep) }
    }

    @objc func screensDidWake(_ note: Notification) {
        log.write("screens did wake")
        broadcast(.displaysDidWake)
        scheduleReassert(after: 0.5, reason: "screen wake")
    }

    @objc func sessionResigned(_ note: Notification) { broadcast(.sessionResignedActive) }
    @objc func sessionBecameActive(_ note: Notification) {
        broadcast(.sessionBecameActive)
        scheduleReassert(after: 0.5, reason: "session became active")
    }

    @objc func screenLocked(_ note: Notification) {
        log.write("screen locked")
        broadcast(.screenLocked)
    }

    @objc func screenUnlocked(_ note: Notification) {
        log.write("screen unlocked")
        broadcast(.screenUnlocked)
        scheduleReassert(after: 0.5, reason: "unlock")
    }

    /// macOS sends several of these for one change: they are acted on after 0.5 s of quiet
    /// (`performDisplayChange`, AgentController+Layout).
    @objc func screenParametersChanged(_ note: Notification) {
        log.write("display configuration changed (acted on after \(Self.displayQuiet) s of quiet)")
        scheduleDisplayChange()
    }

    @objc func occlusionChanged(_ note: Notification) {
        guard let window = note.object as? NSWindow else { return }
        for session in sessions.values where session.surface.owns(window) {
            session.syncOcclusion()
        }
        evaluatePlaybackRules(reason: "the cover of a window changed")
    }

    var pendingReassertReason = ""

    /// One debounced repair for a burst of notifications.
    func scheduleReassert(after delay: TimeInterval, reason: String) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performReassert), object: nil)
        pendingReassertReason = reason
        perform(#selector(performReassert), with: nil, afterDelay: delay)
    }

    @objc func performReassert() {
        let reason = pendingReassertReason
        reconcileScreens(reason: reason)
        for session in sessions.values {
            Task { await session.checkHealth() }
        }
        for session in screensaver?.sessions.values.map({ $0 }) ?? [] { session.reassert(reason: reason) }
    }

    @objc func watchdogFired(_ timer: Timer) {
        // Re-read the real state: a missed notification must not hold playback forever.
        let session = DisplayInfo.sessionState()
        let locked = lockNotificationSuffix.isEmpty ? session.locked : nil
        globalPolicy.handle(.sync(locked: locked, displayAsleep: nil, sessionOnConsole: session.onConsole))
        screensaver?.policyEvent(.sync(locked: locked, displayAsleep: nil, sessionOnConsole: session.onConsole))
        for display in sessions.values {
            let asleep = ignoreDisplaySleep ? nil : display.physicalIDs.allSatisfy { DisplayInfo.isAsleep($0) }
            display.apply(.sync(locked: locked, displayAsleep: asleep, sessionOnConsole: session.onConsole))
            display.reassert(reason: "watchdog")
            Task { await display.checkHealth() }
        }
        powerMonitor.refresh()
        evaluatePlaybackRules(reason: "watchdog")
    }

    // MARK: Requests

    /// Handles one request line and returns the reply line.
    func handle(line: String) async -> String {
        let request: ControlRequest
        switch ControlRequest.parse(line: line) {
        case .failure(let error):
            log.write("request rejected: \(error.message)")
            return await reply(failure: Failure(error.code, error.message))
        case .success(let parsed):
            request = parsed
        }
        if case .status = request {
            return await reply(failure: nil)
        }
        if case .testHook(let hook, let values) = request {
            guard testHooks else {
                return await reply(failure: Failure(.badRequest, "unknown request \"test-hook\" (the agent was not started with \(Self.testHooksVariable)=1)"))
            }
            log.write("TEST HOOK request: \(request.encodedLine())")
            lastMenuOpening = nil
            let outcome = await performTestHook(hook, values)
            let opens = hook == "menu-click" ? lastMenuOpening : (hook == "hotkey" ? lastHotkeyOpening : nil)
            return await reply(failure: outcome.failure, menu: outcome.menu, opens: opens)
        }
        log.write("request: \(request.encodedLine())")
        lastSavedProfile = nil
        let failure = await perform(request)
        if let failure { log.write("request failed [\(failure.code.rawValue)]: \(failure.message)") }
        // Round 3: the reply to `profile save` carries what was saved.
        var profile: ProfileSpec?
        if case .profile(.save, _, _) = request, failure == nil { profile = lastSavedProfile }
        return await reply(failure: failure, profile: profile)
    }

    /// The renderers are asked for fresh figures first (the page, the helper processes), each
    /// within a short limit, so a reply never waits for a renderer that hangs.
    func reply(failure: Failure?, menu: [MenuEntry]? = nil, opens: MenuOpening? = nil, profile: ProfileSpec? = nil) async -> String {
        for session in sessions.values.sorted(by: { $0.displayID < $1.displayID }) {
            await session.refreshStatus(limit: Self.statusRefreshLimit)
        }
        return ControlReply(failure: failure, state: currentState(), menu: menu, opens: opens, profile: profile).encodedLine()
    }

    func currentState() -> AgentState {
        let now = clock.now()
        let displays = sessions.values.sorted { $0.displayID < $1.displayID }.flatMap { session -> [DisplayState] in
            var states = session.states()
            if let player = playlists[session.displayID] {
                // The time seen so far, up to this moment.
                player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
                let playlist = PlaylistState(runner: player.runner, at: now, timeZone: clock.timeZone)
                for index in states.indices { states[index].playlist = playlist }
            }
            return states
        }.sorted { $0.id < $1.id }
        // Looked up for every reply (a few file checks): a host that is installed or removed
        // while the agent runs shows in the next status.
        let engines = SceneEngines.states(environment: environment, agentExecutable: Bundle.main.executableURL,
                                          hostsDirectory: paths.sceneHosts)
        return AgentState(pid: getpid(), level: hiddenWindows ? "desktop\(Self.hiddenLevelOffset) (test hook)" : levelChoice.rawValue,
                          levelValue: levelValue,
                          displays: displays, process: ProcessStats.current(),
                          capabilities: AgentCapability.names(sceneHostAvailable: engines.contains { $0.available }),
                          restoreSkipped: restoreSkipped, sceneEngines: engines, rules: rules, power: powerMonitor.state,
                          clicks: clickState(), audio: audioHub.status(), screensaver: screensaver?.status(),
                          layout: layout.rawValue, span: spanState(), displayChanges: displayChanges, testSplitDisplays: splitCount,
                          snapshot: snapshotState(), steamRow: steamRow.currentStatus(),
                          windowAppOpen: windowAppOpen, catalogue: catalogueState())
            .withRoundThree(appRules: appRules, activeAppRule: activeAppRule, hotkeys: hotkeyStates(),
                            hotkeyRegistrar: hotkeyRegistrar.kind.rawValue, profiles: profileSummaries())
    }

    /// `state.clicks`: the counts, and what is watched at this moment.
    func clickState() -> ClickState {
        var state = clickCounts
        state.monitoring = clickMonitor != nil
        state.pointer = pointerTimer != nil
        return state
    }

    /// `origin`: who asks. A request of the owner (a client, the menu, a hot key) that changes
    /// what shows ends what a loading application rule would give back when it ends (round 3).
    /// Only once it has changed something: a request that fails (a missing file, an unknown
    /// display or profile) leaves the give-back as it was (review of round 3). A request carried
    /// out in the chain of `set` requests is judged there (`serialized`), before a give-back that
    /// waits behind it; the others here.
    func perform(_ incoming: ControlRequest, origin: RequestOrigin = .owner) async -> Failure? {
        if isShuttingDown { return Failure(.busy, "the agent is shutting down") }
        var owner = origin == .owner && Self.changesWhatShows(incoming) ? incoming.name : nil
        // The layout there is already changes nothing.
        if case .setLayout(let new) = incoming, new == layout { owner = nil }
        return await OwnerChoice.$request.withValue(owner) {
            let before = owner == nil ? nil : self.savedChoice()
            let failure = await self.carryOut(incoming)
            if let owner, failure == nil || self.savedChoice() != before { self.noteOwnerChoice(owner) }
            return failure
        }
    }

    /// What the saved state names for the displays now: a request of the owner that ends with a
    /// failure counts as his choice only when it changed this (one display of several took it).
    func savedChoice() -> WallpaperSnapshot {
        persisted.snapshot(takenAt: 0)
    }

    private func carryOut(_ incoming: ControlRequest) async -> Failure? {
        // In `clone` and `span` a request about the wallpaper of one display is about every
        // display's (AgentController+Layout).
        let request: ControlRequest
        switch sharedRequest(incoming) {
        case .success(let shared): request = shared
        case .failure(let failure): return failure
        }
        switch request {
        case .status:
            return nil
        case .quit:
            // The reply is written first; the agent then ends as it does for SIGTERM (status 0).
            log.write("quit requested")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
            return nil
        case .mute(let muted, let display):
            return await setMuted(muted, display: display)
        case .pause(let display):
            let chosen = targets(display)
            guard !chosen.isEmpty else { return unknownDisplay(display) }
            chosen.forEach { $0.apply(.userPause) }
            return nil
        case .stopPlayback(let display):
            // Windows «stop»: held, the renderer unloaded, the wallpaper (and a playlist) kept.
            let chosen = targets(display)
            guard !chosen.isEmpty else { return unknownDisplay(display) }
            chosen.forEach { $0.apply(.userStop) }
            return nil
        case .play(let display):
            let chosen = targets(display)
            guard !chosen.isEmpty else { return unknownDisplay(display) }
            chosen.forEach { $0.apply(.userPlay) }
            return nil
        case .restore:
            return restoreAfterSkip()
        case .resume(let display):
            let chosen = targets(display)
            guard !chosen.isEmpty else { return unknownDisplay(display) }
            chosen.forEach { $0.apply(.userResume) }
            return nil
        case .stop(let display):
            let chosen = targets(display)
            guard !chosen.isEmpty else { return unknownDisplay(display) }
            for session in chosen { endPlaylist(on: session, because: "stop") }
            if display == nil { parkedPlaylists.removeAll() }
            chosen.forEach { $0.stop() }
            persisted.recordStop(displayUUID: display == nil ? nil : chosen.first?.uuid)
            save()
            withdrawPreparingSetIfStopped()
            return nil
        case .set(let path, let display, let muted, let properties, let allowNetwork, let engine, let options, let presetRoot, let fade,
                  let resetStorage):
            // Taken now, not when the request reaches the head of the chain: a `stop` or `pause`
            // that arrives while the file is still being prepared must win over this request.
            let chosen = targets(display)
            guard !chosen.isEmpty else { return unknownDisplay(display) }
            let tickets = Tickets(uniqueKeysWithValues: chosen.map { ($0.displayID, $0.ticket(userRequest: true)) })
            var wanted = SetWish(path: path, muted: muted, properties: properties, allowNetwork: allowNetwork,
                                 engine: engine, options: options, restoring: false, presetRoot: presetRoot)
            wanted.fade = fade
            wanted.resetStorage = resetStorage
            return await serialized(tickets: tickets) {
                await self.setWallpaper(wanted, display: display, tickets: tickets)
            }
        case .setProperties(let properties, let display):
            return await setProperties(properties, display: display)
        case .setOptions(let options, let display):
            return await setOptions(options, display: display)
        case .setPlaylist(let playlist, let display):
            return await setPlaylist(playlist, display: display)
        case .next(let display):
            return await stepPlaylists(.next, display: display)
        case .previous(let display):
            return await stepPlaylists(.previous, display: display)
        case .setRules(let changes):
            return await setRules(changes)
        case .audioPermission:
            return await audioHub.requestPermission()
        case .setScreensaver(let changes):
            return setScreensaver(changes)
        case .setLayout(let new):
            return await setLayout(new)
        case .snapshot(let action):
            return await snapshot(action)
        case .testDisplays(let count):
            return await testDisplays(count)
        case .screensaver(let action):
            guard let screensaver else { return Failure(.busy, "the agent is starting") }
            switch action {
            case .start: return await screensaver.requestStart()
            case .stop:
                screensaver.requestStop()
                return nil
            }
        case .setAppRules(let rules):
            return setAppRules(rules)
        case .setHotkeys(let hotkeys):
            return setHotkeys(hotkeys)
        case .profile(let action, let name, let profile):
            return await profileRequest(action, name: name, profile: profile)
        case .resetWebStorage(let path):
            return await resetWebStorage(path: path)
        case .testHook:
            return Failure(.badRequest, "unknown request \"test-hook\"")
        }
    }

    /// Who asked for a request (round 3 of 1.0.0).
    enum RequestOrigin {
        /// The owner: a client of the socket, the menu, a hot key.
        case owner
        /// A loading application rule, or its end.
        case appRule
    }

    /// The requests that change what the displays show by the owner's choice.
    static func changesWhatShows(_ request: ControlRequest) -> Bool {
        switch request {
        case .set, .setPlaylist, .stop, .setLayout: return true
        case .profile(let action, _, _): return action == .load
        case .snapshot(let action): return action == .restore
        default: return false
        }
    }

    /// Changes playback options of the wallpaper that is shown. Carried out at once, like
    /// `pause`; the values are saved with the wallpaper, like the ones given with `set`.
    func setOptions(_ changes: OptionChanges, display: UInt32?) async -> Failure? {
        let chosen = targets(display)
        guard !chosen.isEmpty else { return unknownDisplay(display) }
        let shown = chosen.filter { $0.current != nil }
        guard !shown.isEmpty else { return noWallpaper(display) }
        var failures: [Failure] = []
        for session in shown {
            guard let path = session.current?.item.source.path else { continue }
            if let error = await session.setOptions(changes) {
                failures.append(shown.count > 1 ? error.prefixed("display \(session.displayID): ") : error)
            } else if let current = session.current {
                persisted.recordOptions(current.optionChanges, path: path, displayUUID: session.uuid)
            }
        }
        if failures.count < shown.count { save() }
        return Failure.joined(failures)
    }

    /// Keeps what comparing scene engines came to for an item (`ScenePlan.remembered`).
    func remember(_ outcome: SceneEngineOutcome, itemKey: String) {
        persisted.recordSceneOutcome(outcome, itemKey: itemKey)
        save()
        log.write("scene \(itemKey): engines were compared; \(outcome.engine) is kept for this scene from now on"
            + (outcome.picture.map { ", picture \($0)" } ?? "") + " ("
            + outcome.others.map { "\($0.engine): \($0.error)" }.joined(separator: "; ") + ")")
    }

    /// Drops what comparing scene engines came to for an item, and says why in the log.
    func forgetOutcome(itemKey: String, why: String) {
        guard persisted.forgetSceneOutcome(itemKey: itemKey) else { return }
        save()
        log.write("scene \(itemKey): what was remembered about its engines is dropped (\(why))")
    }

    /// Changes property values of the wallpaper that is shown. Carried out at once, like `pause`:
    /// it applies to what is on screen now, not to a `set` that is still being prepared.
    func setProperties(_ values: [String: ControlValue], display: UInt32?) async -> Failure? {
        let chosen = targets(display)
        guard !chosen.isEmpty else { return unknownDisplay(display) }
        let shown = chosen.filter { $0.current != nil }
        guard !shown.isEmpty else { return noWallpaper(display) }
        // Every display is asked first, so that a value one of them refuses changes none of them.
        for session in shown {
            if let refusal = session.refusal(for: values) {
                return shown.count > 1 ? refusal.prefixed("display \(session.displayID): ") : refusal
            }
        }
        var failures: [Failure] = []
        for session in shown {
            if let error = await session.setProperties(values) {
                failures.append(shown.count > 1 ? error.prefixed("display \(session.displayID): ") : error)
            } else if let current = session.current {
                persisted.recordProperties(current.properties.overrideValues, path: current.item.source.path,
                                           displayUUID: session.uuid)
            }
        }
        if failures.count < shown.count { save() }
        return Failure.joined(failures)
    }

    func noWallpaper(_ display: UInt32?) -> Failure {
        Failure(.noWallpaper, display == nil ? "no wallpaper is shown" : "no wallpaper is shown on display \(display ?? 0)")
    }

    /// Changes the sound of the wallpaper that is shown. Carried out at once, like `pause`; the
    /// value is saved with the wallpaper, like the one given with `set`.
    func setMuted(_ muted: Bool, display: UInt32?) async -> Failure? {
        let chosen = targets(display)
        guard !chosen.isEmpty else { return unknownDisplay(display) }
        let shown = chosen.filter { $0.current != nil }
        guard !shown.isEmpty else { return noWallpaper(display) }
        var failures: [Failure] = []
        for session in shown {
            guard let path = session.current?.item.source.path else { continue }
            let key = session.current?.playlistKey
            if let error = await session.setMuted(muted) {
                failures.append(shown.count > 1 ? error.prefixed("display \(session.displayID): ") : error)
            } else if let key, let player = playlists[session.displayID], player.runner.setMuted(muted, key: key) {
                // A playlist item keeps the sound with it, in the saved playlist (README, "Playlists").
                persistPlaylist(player, on: session)
            } else {
                persisted.recordMuted(muted, path: path, displayUUID: session.uuid)
            }
        }
        if failures.count < shown.count { save() }
        return Failure.joined(failures)
    }

    /// What a `set` request, or a restore at start, asks for.
    struct SetWish {
        let path: String
        let muted: Bool
        let properties: [String: ControlValue]
        let allowNetwork: Bool
        /// The scene engine: a registry name, or `auto`. Says nothing for a wallpaper that is
        /// not a scene.
        let engine: String
        /// The playback options the owner set.
        let options: OptionChanges
        /// True at start: nothing is saved, and a saved value the item no longer accepts is
        /// skipped instead of refusing the wallpaper.
        let restoring: Bool
        /// A playlist item: values the item does not accept are skipped (listed in `issues`), as
        /// at a restore, because a playlist lives long; nothing is saved by the `set` itself.
        var lenient = false
        /// Capability `preset-files`: the preset folder the request named, an absolute path.
        var presetRoot: String?
        /// Round 3 of 1.0.0 (capability `set-transition`): the seconds of a fade from the
        /// wallpaper that shows («Выцветание»); nil: none.
        var fade: Double?
        /// Round 3 (capability `reset-web-storage`): a web page's own storage is emptied first.
        var resetStorage = false
    }

    /// Runs `set` operations strictly one after another.
    func serialized(tickets: Tickets, _ operation: @escaping @MainActor () async -> Failure?) async -> Failure? {
        let previous = setTail
        let box = TaskBox()
        let task = Task { @MainActor () -> Failure? in
            await previous?.value
            if let own = box.task { self.preparing = (own, tickets) }
            defer { self.preparing = nil }
            // A request of the owner that changes what shows (`perform`, inherited by this task):
            // it counts as his choice here, before what waits behind it in the chain runs.
            guard let owner = OwnerChoice.request else { return await operation() }
            let before = self.savedChoice()
            let failure = await operation()
            if failure == nil || self.savedChoice() != before { self.noteOwnerChoice(owner) }
            return failure
        }
        box.task = task
        setTail = Task { _ = await task.value }
        return await task.value
    }

    /// Returns when every request that is under way or waiting in the chain of `set` requests now
    /// has finished (the screensaver, before it ends the displays' own scene hosts). Must not be
    /// called from inside the chain.
    func waitForSetRequests() async {
        _ = await serialized(tickets: [:]) { nil }
    }

    /// Lets a task find itself. Only touched on the main actor.
    @MainActor
    final class TaskBox {
        var task: Task<Failure?, Never>?
    }

    static let withdrawnMessage = Failure(.cancelled, "cancelled: a stop request arrived while the wallpaper was being prepared")

    /// True when a `stop` arrived for every display the tickets were taken for. A display that has
    /// been detached was not stopped: the request then ends with "unknown display" instead.
    func isWithdrawn(_ tickets: Tickets) -> Bool {
        !tickets.isEmpty && tickets.allSatisfy { id, ticket in
            sessions[id].map { $0.wasStopped(since: ticket) } ?? false
        }
    }

    /// Called after a `stop`: if the `set` that is being prepared has no display left to show its
    /// wallpaper on, its task is cancelled, which ends a running ffmpeg. Its reply says so.
    func withdrawPreparingSetIfStopped() {
        guard let preparing, isWithdrawn(preparing.tickets) else { return }
        log.write("the set request in preparation was withdrawn by stop")
        preparing.task.cancel()
    }

    func setWallpaper(_ wanted: SetWish, display: UInt32?, tickets: Tickets) async -> Failure? {
        guard !targets(display).isEmpty else { return unknownDisplay(display) }
        // A stop that arrived while this request waited in the chain: nothing is prepared at all.
        if isWithdrawn(tickets) { return Self.withdrawnMessage }

        let wallpaper: ShownWallpaper
        switch await makeWallpaper(wanted, tickets: tickets) {
        case .success(let made): wallpaper = made
        case .failure(let failure): return failure
        }
        let item = wallpaper.item
        let properties = wallpaper.properties

        // A stop for every display this request was meant for: a remuxed copy stays in the cache,
        // the wallpaper is not shown.
        if isWithdrawn(tickets) { return Self.withdrawnMessage }
        // Displays may have changed while the file was being prepared.
        let chosen = targets(display)
        guard !chosen.isEmpty else { return unknownDisplay(display) }
        guard !isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
        var failures: [Failure] = []
        func fail(_ session: DisplaySession, _ error: Failure) {
            failures.append(chosen.count > 1 ? error.prefixed("display \(session.displayID): ") : error)
        }
        for session in chosen {
            // A display that appeared while the file was prepared has no ticket and is served.
            let ticket = tickets[session.displayID]
            if let ticket, session.wasStopped(since: ticket) {
                fail(session, Self.withdrawnMessage)
                continue
            }
            // A single wallpaper ends the display's playlist (not a restore: it shows what is saved).
            if !wanted.restoring { endPlaylist(on: session, because: "a single wallpaper was set") }
            if let error = await session.start(wallpaper, ticket: ticket, fade: wanted.fade) {
                fail(session, error)
            }
        }
        if !wanted.restoring, failures.count < chosen.count {
            if display == nil { parkedPlaylists.removeAll() }
            // A display that was stopped on its own while this request was under way keeps its stop.
            let stopped = chosen.compactMap { session -> String? in
                guard let ticket = tickets[session.displayID], session.wasStopped(since: ticket) else { return nil }
                return session.uuid
            }
            persisted.recordSet(path: item.source.path, muted: wanted.muted, displayUUID: display == nil ? nil : chosen.first?.uuid,
                                stoppedMeanwhile: stopped, properties: properties.overrideValues,
                                allowNetwork: wallpaper.allowNetwork,
                                engine: item.kind == .scene ? wanted.engine : SceneEngines.automatic, options: wanted.options,
                                presetRoot: wanted.presetRoot)
            save()
            // The owner chose a wallpaper and it shows: the note about the skipped restore is over.
            restoreSkipped = nil
        }
        return Failure.joined(failures)
    }

    /// What a `set`, a restore or a playlist item asks for, made ready to show: the item read,
    /// its property values checked (a refused value leaves the wallpaper that is showing alone),
    /// a video's file prepared (remuxed when it has to be), a scene's engines and base files
    /// found.
    func makeWallpaper(_ wanted: SetWish, tickets: Tickets) async -> Result<ShownWallpaper, Failure> {
        let item: ResolvedItem
        switch ItemResolver.resolve(path: wanted.path, libraryItems: paths.libraryItems) {
        case .success(let resolved): item = resolved
        case .failure(let error): return .failure(error.failure)
        }

        var properties = PropertySet(item: item)
        if wanted.restoring || wanted.lenient {
            properties.restore(wanted.properties)
        } else {
            if case .failure(let error) = properties.apply(wanted.properties, replacing: true) {
                return .failure(Failure(.invalidProperty, error.description))
            }
            if item.kind == .video, !wanted.properties.isEmpty {
                return .failure(Failure(.invalidProperty, "property values were given, but a video wallpaper has no properties that can change what it shows"))
            }
            if item.kind != .web, wanted.allowNetwork {
                return .failure(Failure(.badRequest, "allowNetwork was given, but only a web wallpaper can use the network"))
            }
            if item.kind == .image, !wanted.properties.isEmpty {
                return .failure(Failure(.invalidProperty, "property values were given, but a picture has no properties"))
            }
            if item.kind != .web, wanted.resetStorage {
                return .failure(Failure(.badRequest, "resetStorage was given, but only a web wallpaper has web storage"))
            }
        }

        let content: ShownWallpaper.Content
        switch item.kind {
        case .video:
            // Cache files being played must survive the eviction that follows a new remux.
            let inUse = Set(sessions.values.compactMap { session -> String? in
                guard let media = session.current?.media, media.remuxed else { return nil }
                return media.playback.lastPathComponent
            })
            switch await preparer.prepare(item.media, keep: inUse) {
            case .success(let prepared):
                if prepared.remuxed {
                    log.write("\(item.media.lastPathComponent) plays from its remuxed copy \(prepared.playback.path)")
                }
                content = .video(prepared)
            case .failure(let error):
                return .failure(isWithdrawn(tickets) ? Self.withdrawnMessage : Failure(.unsupportedMedia, error.description))
            }
        case .web:
            guard let folder = item.folder else { return .failure(Failure(.invalidItem, "a web wallpaper needs an item folder")) }
            content = .web(WebItemIdentity.derive(folder: folder, libraryItems: paths.libraryItems, runtimeDirectory: paths.directory))
        case .scene:
            guard let folder = item.folder else { return .failure(Failure(.invalidItem, "a scene wallpaper needs an item folder")) }
            switch scenePlan(folder: folder, payload: item.payload, request: wanted.engine) {
            case .success(let plan): content = .scene(plan)
            case .failure(let failure): return .failure(failure)
            }
        case .image:
            content = .image(item.payload)
        }
        // Capability `preset-files`: the folder whose `files/` stand behind a web wallpaper's own
        // folder. The one the request names; without one, the folder of the preset the request
        // named as its path (a preset shows the item it depends on with its own files).
        var presetRoot: URL?
        if let named = wanted.presetRoot {
            let folder = URL(fileURLWithPath: named).standardizedFileURL
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                presetRoot = folder
            } else if wanted.restoring || wanted.lenient {
                properties.note("the preset folder \(folder.path) is not there; its files are not served")
            } else {
                return .failure(Failure(.notFound, "presetRoot is not a folder: \(folder.path)"))
            }
        } else if let preset = item.preset {
            presetRoot = preset.folder
        }
        var wallpaper = ShownWallpaper(item: item, content: content, muted: wanted.muted,
                                       allowNetwork: item.kind == .web && wanted.allowNetwork,
                                       presetRootRequest: wanted.presetRoot, presetRoot: item.kind == .web ? presetRoot : nil,
                                       properties: properties)
        wallpaper.optionChanges = wanted.options
        wallpaper.clearStorage = item.kind == .web && wanted.resetStorage
        // 1.1.0 (contract rule 3): whether the scene has a sound layer decides whether a rule
        // with the action `pause-picture` keeps it playing for its sound or holds it.
        if item.kind == .scene {
            let payload = item.payload
            let sceneFile = item.project?.file
            wallpaper.declaresSound = await Task.detached(priority: .utility) {
                SceneSound.declares(payload: payload, sceneFile: sceneFile)
            }.value
        }
        return .success(wallpaper)
    }

    /// Everything a scene needs besides the item, each missing part with its own code: the
    /// engines to try with their host executables (`scene-host-missing` when none is there, or
    /// the one that was named is not) and the Wallpaper Engine base files (`assets-missing`).
    ///
    /// `request` is what the `set` asked for: `auto` (the engines of the order in force that
    /// have a host, in that order, with a remembered comparison for this item first) or the
    /// name of one engine.
    func scenePlan(folder: URL, payload: URL, request: String) -> Result<ScenePlan, Failure> {
        let entries: [SceneEngineEntry]
        switch SceneEngines.entries(for: request, environment: environment) {
        case .success(let list): entries = list
        case .failure(let failure): return .failure(failure)
        }
        var hosts: [(entry: SceneEngineEntry, url: URL)] = []
        var missing: [SceneEngineAttempt] = []
        for entry in entries {
            switch SceneEngines.locateHost(entry, environment: environment, agentExecutable: Bundle.main.executableURL,
                                           hostsDirectory: paths.sceneHosts) {
            case .success(let url): hosts.append((entry, url))
            case .failure(let failure): missing.append(SceneEngineAttempt(engine: entry.name, failure: failure))
            }
        }
        guard !hosts.isEmpty else {
            let text = missing.count == 1 ? missing[0].error
                : "no scene engine has a host: " + missing.map(\.error).joined(separator: "; ")
            return .failure(Failure(.sceneHostMissing, text))
        }
        let assets: URL
        switch SceneEngines.locateAssets(environment: environment, libraryAssets: paths.baseAssets) {
        case .success(let url): assets = url
        case .failure(let failure): return .failure(failure)
        }
        let key = WebItemIdentity.derive(folder: folder, libraryItems: paths.libraryItems, runtimeDirectory: paths.directory).itemKey
        var candidates = hosts.map { host in
            SceneSetup(engine: host.entry.name, hostExecutable: host.url,
                       hostArguments: host.entry.hostArguments(memoryLimitBytes: sceneMemoryLimit)
                           + SceneEngines.testArguments(environment: environment, engine: host.entry),
                       assets: assets,
                       cacheDirectory: paths.sceneCache(engine: host.entry.name),
                       storageDirectory: paths.sceneStorage(itemKey: key), itemKey: key,
                       idleSeconds: sceneIdleSeconds, memoryLimitBytes: sceneMemoryLimit)
        }
        let modified = SceneEngines.sceneModified(payload: payload)
        let identities = Dictionary(hosts.map { ($0.entry.name, SceneEngines.hostIdentity($0.url)) }, uniquingKeysWith: { first, _ in first })
        var remembered: SceneEngineOutcome?
        if request != SceneEngines.automatic {
            // The owner chose the engine himself. What the agent had found out by comparing
            // is his to overrule: it is dropped, so that «auto» afterwards compares afresh
            // (review of increment 5: a wrong outcome could not be got rid of).
            forgetOutcome(itemKey: key, why: "the engine \(request) was asked for by name")
        } else if let outcome = persisted.sceneOutcome(itemKey: key, sceneModified: modified, hosts: identities),
                  let index = candidates.firstIndex(where: { $0.engine == outcome.engine }) {
            // The engine that won the comparison goes first; nothing is compared again.
            candidates.insert(candidates.remove(at: index), at: 0)
            remembered = outcome
        } else {
            // Found for another scene file, with other host executables (an update replaced an
            // engine) or for an engine that is gone: it says nothing about what is here now.
            forgetOutcome(itemKey: key, why: "the scene file or a scene host has changed since")
        }
        return .success(ScenePlan(request: request, candidates: candidates, unavailable: missing, remembered: remembered,
                                  sceneModified: modified, hosts: identities))
    }

    /// `set-screensaver`: the names given change, are saved and apply at once.
    func setScreensaver(_ changes: ScreensaverChanges) -> Failure? {
        guard let screensaver else { return Failure(.busy, "the agent is starting") }
        if let failure = screensaver.set(changes) { return failure }
        persisted.screensaver = screensaver.settings
        save()
        return nil
    }

    func save() {
        do {
            try persisted.save(to: paths.state)
        } catch {
            log.write("could not save state: \(error.localizedDescription)")
        }
    }

    // MARK: Menu-bar item

    func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "play.rectangle", accessibilityDescription: MenuText.accessibilityName)
            image?.isTemplate = true
            button.image = image
            if image == nil { button.title = MenuText.fallbackTitle }
            button.setAccessibilityLabel(MenuText.accessibilityName)
            button.toolTip = MenuText.accessibilityName
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        rebuild(menu)
        log.write("menu-bar item installed (visible: \(item.isVisible), symbol image: \(item.button?.image != nil))")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuild(menu)
    }

    /// The entries of the menu for the state now (`StatusMenu`, texts from `MenuText`).
    func menuEntries() -> [MenuEntry] {
        StatusMenu.entries(state: currentState(), appBundle: appBundle, catalogue: catalogueReader.refresh())
    }

    func rebuild(_ menu: NSMenu) {
        fill(menu, with: menuEntries())
    }

    /// One `NSMenuItem` per entry; an entry with `children` gets a submenu of them.
    private func fill(_ menu: NSMenu, with entries: [MenuEntry]) {
        menu.removeAllItems()
        for entry in entries {
            if entry.separator {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: entry.title, action: entry.action == nil ? nil : #selector(menuClicked(_:)),
                                  keyEquivalent: entry.action == "quit" ? "q" : "")
            item.target = self
            item.representedObject = entry.action
            item.isEnabled = entry.enabled && (entry.action != nil || entry.children != nil)
            item.toolTip = entry.detail
            if let checked = entry.checked { item.state = checked ? .on : .off }
            if let children = entry.children {
                let submenu = NSMenu(title: entry.title)
                submenu.autoenablesItems = false
                fill(submenu, with: children)
                item.submenu = submenu
            }
            menu.addItem(item)
        }
    }

    /// The items of a menu `fill` made, read back as entries (the test hook `menu-items`).
    static func entries(of menu: NSMenu) -> [MenuEntry] {
        menu.items.map { item in
            if item.isSeparatorItem { return MenuEntry(title: "", separator: true) }
            return MenuEntry(action: item.representedObject as? String, title: item.title, enabled: item.isEnabled, detail: item.toolTip,
                             checked: item.state == .on ? true : nil, children: item.submenu.map { entries(of: $0) })
        }
    }

    /// The item with this action, in the menu or in one of its submenus.
    static func item(of menu: NSMenu, action: String) -> NSMenuItem? {
        for item in menu.items {
            if item.representedObject as? String == action { return item }
            if let submenu = item.submenu, let found = Self.item(of: submenu, action: action) { return found }
        }
        return nil
    }

    @objc func menuClicked(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? String else { return }
        Task { _ = await menuAction(action, opening: true) }
    }

    /// What a click on the menu does. `opening` false (a test) says what would be opened instead
    /// of opening it (`lastMenuOpening`, and a line in the log). Returns a failure the click ran into.
    func menuAction(_ action: String, opening: Bool) async -> Failure? {
        log.write("menu: \(action)")
        switch action {
        case "pause", "resume":
            // «Возобновить» also ends what `stop-playback` asked for.
            for session in sessions.values { session.apply(action == "pause" ? .userPause : .userPlay) }
            return nil
        case "sound-on", "sound-off":
            return await setMuted(action == "sound-off", display: nil)
        case "hide-icons", "show-icons":
            return await setRules(RuleChanges(hideIcons: action == "hide-icons"))
        case "next":
            return await stepPlaylists(.next, display: nil)
        case "show-installed", "show-screensaver", "show-workshop", "show-settings":
            guard let wanted = StatusMenu.opening(action: action, appBundle: appBundle) else {
                return Failure(.notFound, "the agent does not run from an application bundle, so there is no window to open")
            }
            lastMenuOpening = wanted
            guard opening else {
                log.write("TEST HOOK: the menu would open " + (wanted.url ?? "\(wanted.application ?? "") \((wanted.arguments ?? []).joined(separator: " "))"))
                return nil
            }
            openFromMenu(wanted)
            return nil
        case "quit":
            NSApp.terminate(nil)
            return nil
        default:
            // «Недавние обои» and «Сохраненные списки воспроизведения» (capability `catalogue`).
            if let entry = StatusMenu.choice(action: action, catalogue: catalogueReader.refresh()) {
                return await applyCatalogueChoice(entry)
            }
            // «Сохраненные профили» (round 3, capability `profiles`).
            if let index = StatusMenu.profileIndex(action: action) {
                let profiles = mergedProfiles()
                guard profiles.indices.contains(index) else { return Failure(.noProfile, "the menu has no profile \(index) now") }
                return await perform(.profile(action: .load, name: profiles[index].profile.name, profile: nil))
            }
            return Failure(.badRequest, "the menu has no entry \"\(action)\"")
        }
    }

    /// Opens what a menu entry stands for, on the owner's click only: an address in his default
    /// browser, or the application the agent belongs to with `--show <place>`.
    ///
    /// The application is started as a new instance, because arguments reach only a process
    /// that is started: when the application already runs, the new instance finds its lock held,
    /// hands the place to the running one and ends (the application's own hand-over), and when
    /// it does not run, the new instance is the application.
    func openFromMenu(_ wanted: MenuOpening) {
        if let address = wanted.url, let url = URL(string: address) {
            if !NSWorkspace.shared.open(url) { log.write("menu: could not open \(address)") }
            return
        }
        guard let path = wanted.application else { return }
        let bundle = URL(fileURLWithPath: path)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true
        configuration.arguments = wanted.arguments ?? []
        // A run-time directory of its own (a test, a second installation): the application
        // is told, so that it talks to this agent.
        if !paths.isDefaultLocation {
            configuration.environment = [RuntimePaths.overrideVariable: paths.directory.path]
        }
        NSWorkspace.shared.openApplication(at: bundle, configuration: configuration) { [log] _, error in
            if let error { log.write("menu: could not open \(path): \(error.localizedDescription)") }
        }
    }
}
