import AgentCore
import AppKit

/// The agent's own screensaver (docs/02-architecture.md, "Increment 7 contract", section "Agent:
/// the screensaver"; capability `screensaver`). The pure parts are in AgentCore
/// (`ScreensaverSettings`, `ScreensaverMachine`, `ScreensaverConditions`,
/// `ScreensaverPresentation`); this class reads the idle time and the system, carries out what
/// the machine decides and puts the screensaver on the displays and takes it away again.
///
/// - **Reading.** The idle time once a second while the screensaver is enabled, every 100 ms
///   while it shows, nothing at all while it is off and not showing. The display-sleep
///   assertions only when a start would otherwise happen, and for the status.
/// - **Showing `current`.** Each display's own window is raised to the screensaver's look and
///   counts as uncovered; no second renderer is made. When it ends the window goes back.
/// - **Showing an item.** The displays' own wallpapers are held (the pause reason
///   `screensaver`; a scene's host is ended first and a picture of its last frame stays, so that
///   two scene hosts do not run next to each other); a session of its own per display shows the
///   item in a window of the screensaver's look. When it ends those windows are hidden at once,
///   their renderers ended (a scene host is waited for), and then the displays' own wallpapers
///   play on where they were.
/// - **Input.** A real agent's windows take mouse clicks, the agent makes itself the active
///   application with one key window that swallows every key, hides the cursor, and gives the
///   front back to the application that had it when it ends. A test agent does none of this
///   (`ScreensaverPresentation.plan`): `effects` is the only way to any of it, and it checks the
///   plan and the hidden-window hook again before every step.
@MainActor
final class ScreensaverController {
    private weak var agent: AgentController?
    private let log: FileLog
    private(set) var settings = ScreensaverSettings()
    private(set) var machine = ScreensaverMachine()
    /// What showing it does to the screen (never anything for a test agent).
    let presentation: ScreensaverPresentation
    /// True when the agent was started with `DRIFTGLASS_TEST_HIDDEN_WINDOW=1`: checked again
    /// before every effect, whatever the plan says.
    private let hiddenWindows: Bool

    private var idle: IdleTimeSource
    private var assertions: DisplaySleepAssertions
    private let systemIdle = SystemIdleTime()
    private let systemAssertions = SystemDisplaySleepAssertions()

    /// The system's screen saver, as its notifications say (`didstart` / `didstop`).
    private var systemScreenSaverNotified = false
    /// Test hook `system-screen-saver`: running or not, whatever the system says.
    private var fakeSystemScreenSaver: Bool?
    /// With the lock test hook (`DRIFTGLASS_TEST_LOCK_SUFFIX`) the real screen saver of the owner
    /// is not looked at: only the notifications with the suffix and the test hook count.
    private let notificationSuffix: String

    private var timer: Timer?
    private var timerInterval: TimeInterval?

    /// Raised by every start and end, so that a start that is overtaken gives up.
    private var serial = 0
    /// What it shows while active: `current` or `item`.
    private var shows: String?
    /// The displays whose own window shows it (source `current`).
    private var raisedSessions: [DisplaySession] = []
    /// The sessions that show its own wallpaper (source item), by display.
    private(set) var sessions: [CGDirectDisplayID: DisplaySession] = [:]
    /// The displays whose own wallpapers are held for it (those that show an item of its own).
    private var heldDisplays: Set<CGDirectDisplayID> = []
    private var lastError: Failure?

    // What was done to the owner's screen while it shows (never in a test agent).
    private var frontApplication: NSRunningApplication?
    private var keyWindow: WallpaperWindow?
    private var tookKeyboard = false
    private var cursorHidden = false
    /// The last resort while it shows on the owner's screen (`ScreensaverWatchdogLogic`).
    private let watchdog = ScreensaverWatchdog()

    static let showingInterval: TimeInterval = 0.1
    static let waitingInterval: TimeInterval = 1
    static let systemScreenSaverBundle = "com.apple.ScreenSaver.Engine"

    init(agent: AgentController, environment: [String: String], hiddenWindows: Bool, hiddenLevel: Int, notificationSuffix: String,
         log: FileLog) {
        self.agent = agent
        self.log = log
        self.hiddenWindows = hiddenWindows
        self.notificationSuffix = notificationSuffix
        presentation = ScreensaverPresentation.plan(hiddenTestWindows: hiddenWindows,
                                                    screenSaverLevel: Int(CGWindowLevelForKey(.screenSaverWindow)), hiddenLevel: hiddenLevel)
        idle = systemIdle
        assertions = systemAssertions
        if let text = environment[FakeIdleTime.variable], !text.isEmpty {
            if let seconds = FakeIdleTime.parse(text) {
                idle = FakeIdleTime(seconds: seconds)
                log.write("TEST HOOK: the idle time is a test's (\(FakeIdleTime.variable)=\(text)), not the system's HIDIdleTime")
            } else {
                log.write("TEST HOOK: \(FakeIdleTime.variable)=\(text) is not a number of seconds from 0 to 86400; the system's idle time is read")
            }
        }
        if let text = environment[FakeDisplaySleepAssertions.variable], !text.isEmpty {
            if let held = FakeDisplaySleepAssertions.parse(text) {
                assertions = FakeDisplaySleepAssertions(held: held)
                log.write("TEST HOOK: the display-sleep assertions are a test's (\(FakeDisplaySleepAssertions.variable)=\(text)), not the system's")
            } else {
                log.write("TEST HOOK: \(FakeDisplaySleepAssertions.variable)=\(text) is not none, held or held:<name>; the system's assertions are read")
            }
        }
        if hiddenWindows {
            log.write("TEST HOOK: the screensaver stays at level \(presentation.level) below the desktop picture (it would be \(presentation.intendedLevel)); "
                + "it never activates the agent, never hides the cursor and never touches the front application")
        }
    }

    // MARK: Life

    func start(settings saved: ScreensaverSettings?) {
        settings = saved ?? ScreensaverSettings()
        log.write("screensaver: \(settings.summary)")
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(systemScreenSaverStarted(_:)),
                                name: Notification.Name("com.apple.screensaver.didstart" + notificationSuffix), object: nil)
        distributed.addObserver(self, selector: #selector(systemScreenSaverStopped(_:)),
                                name: Notification.Name("com.apple.screensaver.didstop" + notificationSuffix), object: nil)
        updateTimer()
    }

    /// The agent ends: whatever shows goes at once, and the owner gets his front application,
    /// keyboard and cursor back.
    func shutdown() {
        timer?.invalidate()
        timer = nil
        DistributedNotificationCenter.default().removeObserver(self)
        if machine.isActive {
            serial += 1
            machine.didEnd(.request)
            watchdog.disarm()
            giveInputBack()
            for session in raisedSessions { session.lower() }
            raisedSessions = []
        }
        for session in sessions.values { session.shutdown() }
        sessions = [:]
    }

    // MARK: Settings

    func set(_ changes: ScreensaverChanges) -> Failure? {
        let before = settings
        settings = changes.applied(to: settings)
        let changed = settings.differences(from: before)
        log.write("screensaver: \(settings.summary)" + (changed.isEmpty ? " (nothing changed)" : " (changed: \(changed.joined(separator: ", ")))"))
        // A new source or threshold is a new start: what an earlier failure said is over.
        if changed.contains("source") { lastError = nil }
        updateTimer()
        return nil
    }

    // MARK: Reading

    /// One timer: every 100 ms while it shows, once a second while it is enabled, none otherwise.
    private func updateTimer() {
        let wanted: TimeInterval? = machine.isActive ? Self.showingInterval : (settings.enabled ? Self.waitingInterval : nil)
        guard wanted != timerInterval || (wanted != nil && timer == nil) else { return }
        timer?.invalidate()
        timer = nil
        timerInterval = wanted
        guard let wanted else { return }
        let timer = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = wanted / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard let seconds = idle.idleSeconds() else { return }
        switch machine.tick(now: MonotonicClock.seconds(), idle: seconds, settings: settings, block: { self.block() }) {
        case .start:
            log.write("screensaver: starts after \(Int(seconds)) s without input")
            Task { _ = await self.present(serial: self.beginSerial()) }
        case .end(let reason):
            end(reason)
        case .none:
            break
        }
        updateTimer()
    }

    private func beginSerial() -> Int {
        serial += 1
        lastError = nil
        updateTimer()
        return serial
    }

    /// What the agent knows now about what keeps the screensaver from starting.
    func conditions() -> ScreensaverConditions {
        let reasons = agent?.globalPolicy.reasons ?? []
        // Round 3 of 1.0.0: each display shows its own source (`displays`), or the common one.
        let hasWallpaper = plan().contains { entry in
            switch entry.source {
            case .current: return agent?.sessions.values.contains { $0.current != nil && $0.panes.contains { $0.id == entry.display.id } } ?? false
            case .item(let item): return FileManager.default.fileExists(atPath: item.path)
            }
        }
        return ScreensaverConditions(locked: reasons.contains(.screenLocked) || reasons.contains(.sessionInactive),
                                     displayAsleep: reasons.contains(.displayAsleep) || reasons.contains(.systemAsleep),
                                     systemScreenSaver: systemScreenSaverRuns,
                                     powerRuleHolds: reasons.contains(.battery) || reasons.contains(.lowPower),
                                     hasWallpaper: hasWallpaper)
    }

    func block() -> ScreensaverBlock? {
        conditions().block(settings: settings, mediaHeld: { !self.mediaHolders().isEmpty })
    }

    /// The system's screen saver runs: its notifications say so, or its process is there.
    var systemScreenSaverRuns: Bool {
        if let fakeSystemScreenSaver { return fakeSystemScreenSaver }
        if systemScreenSaverNotified { return true }
        guard notificationSuffix.isEmpty else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: Self.systemScreenSaverBundle).isEmpty
    }

    /// Processes other than the agent and its helpers that keep the display awake.
    func mediaHolders() -> [DisplaySleepHolder] {
        assertions.holders(excluding: ownProcesses())
    }

    /// The agent, its scene hosts, the web content and other helpers of its renderers, and the audio helper.
    private func ownProcesses() -> Set<Int32> {
        var pids: Set<Int32> = [getpid()]
        var all = Array(sessions.values)
        if let agent { all += agent.sessions.values }
        for session in all {
            guard let status = session.renderer?.status else { continue }
            pids.formUnion(status.processes.map(\.pid))
            if let host = status.scene?.hostPid, host > 1 { pids.insert(host) }
            if let content = status.web?.contentProcess { pids.insert(content) }
        }
        if let helper = agent?.audioHub.status().helperPid { pids.insert(helper) }
        return pids
    }

    // MARK: Events

    @objc private func systemScreenSaverStarted(_ note: Notification) {
        log.write("the system's screen saver started")
        systemScreenSaverNotified = true
        end(.systemScreenSaver)
    }

    @objc private func systemScreenSaverStopped(_ note: Notification) {
        log.write("the system's screen saver stopped")
        systemScreenSaverNotified = false
    }

    /// An event of the pause policy: lock, sleep and another session end it; every event reaches
    /// the screensaver's own sessions (the power rules hold its wallpaper as any other).
    func policyEvent(_ event: PolicyEvent) {
        switch event {
        case .screenLocked: end(.locked)
        case .displaysDidSleep: end(.displayAsleep)
        case .systemWillSleep: end(.systemAsleep)
        case .sessionResignedActive: end(.sessionInactive)
        case .sync(let locked, let asleep, let onConsole):
            if locked == true { end(.locked) } else if asleep == true { end(.displayAsleep) } else if onConsole == false { end(.sessionInactive) }
        default: break
        }
        for session in sessions.values { session.apply(event) }
    }

    /// A display came or went while it showed: it ends (the next start covers what is there then).
    func displaysChanged() {
        end(.displaysChanged)
    }

    // MARK: Requests

    /// `{"request":"screensaver","action":"start"}`: shows it now, unless the owner could not
    /// see it (locked, asleep, the system's screen saver) or there is nothing to show. The reply
    /// comes when it shows.
    func requestStart() async -> Failure? {
        guard !machine.isActive else { return nil }
        if let block = conditions().requestBlock {
            if block == .noWallpaper {
                let sources = plan().map(\.source)
                let text = sources.allSatisfy { $0 == .current } ? "no display shows a wallpaper"
                    : "the screensaver's wallpaper is not there (\(sources.compactMap { $0.item?.path }.joined(separator: ", ")))"
                return Failure(.noWallpaper, "the screensaver has nothing to show: \(text)")
            }
            return Failure(.screensaverBlocked, "the screensaver cannot be shown now: \(block.rawValue)")
        }
        guard machine.requestStart(now: MonotonicClock.seconds()) else { return nil }
        log.write("screensaver: starts on request")
        return await present(serial: beginSerial())
    }

    /// `{"request":"screensaver","action":"stop"}`.
    func requestStop() {
        end(.request)
    }

    // MARK: Showing

    private var look: DisplaySession.ScreensaverLook {
        DisplaySession.ScreensaverLook(level: presentation.level,
                                       behavior: presentation.joinsFullScreenSpaces ? WallpaperSurface.screensaverBehavior : WallpaperSurface.collectionBehavior,
                                       takesMouse: presentation.takesMouse)
    }

    /// Puts the screensaver on every display. Returns the failure of an item that could not be
    /// shown (the screensaver has ended then).
    /// What each display shows (round 3 of 1.0.0, capability `screensaver-displays`): its own
    /// source when it has one, otherwise the common `source`. In the layout `span` every display
    /// shows the common source (the span is one window of the agent for all of them).
    func plan() -> [(display: DisplayDescription, source: ScreensaverSource)] {
        guard let agent else { return [] }
        let span = agent.layout == .span
        return agent.displays.map { ($0, span ? settings.source : settings.source(forDisplayUUID: $0.uuid)) }
    }

    private func present(serial mine: Int) async -> Failure? {
        guard let agent else { return nil }
        // From the first raised window on: should this thread ever hang, an input still frees the
        // owner's screen within a few seconds.
        if mayTouchTheOwnersScreen { watchdog.arm() }
        readFrontApplication()
        let plan = self.plan()
        let currentDisplays = Set(plan.filter { $0.source == .current }.map(\.display.id))
        let itemDisplays = plan.compactMap { entry -> (display: DisplayDescription, item: PlaylistItem)? in
            entry.source.item.map { (entry.display, $0) }
        }
        shows = itemDisplays.isEmpty ? ScreensaverSource.currentName : (currentDisplays.isEmpty ? "item" : "mixed")
        if !currentDisplays.isEmpty {
            // Each such display's own wallpaper: its window is raised (in `span` the span's).
            raisedSessions = agent.sessions.values.sorted { $0.displayID < $1.displayID }.filter { session in
                session.panes.contains { currentDisplays.contains($0.id) }
            }
            for session in raisedSessions { session.raise(to: look) }
            log.write("screensaver: shows the current wallpapers of \(raisedSessions.count) display(s)")
            // Nothing is in front of a raised window: the rules about the application in
            // front let the wallpaper go from now on (AgentController.evaluatePlaybackRules).
            agent.evaluatePlaybackRules(reason: "the screensaver shows the displays' own wallpapers")
        }
        if !itemDisplays.isEmpty {
            // The displays that show an item: their own wallpapers are held for it.
            setOwnHeld(Set(itemDisplays.map(\.display.id)))
            // One wallpaper per distinct item (a display with an item of its own gets its own).
            var made: [(item: PlaylistItem, wallpaper: ShownWallpaper)] = []
            for entry in itemDisplays where !made.contains(where: { $0.item == entry.item }) {
                let item = entry.item
                let wish = AgentController.SetWish(path: item.path, muted: item.muted, properties: item.properties, allowNetwork: item.allowNetwork,
                                                   engine: item.engine, options: item.options, restoring: false, lenient: true,
                                                   presetRoot: item.presetRoot)
                switch await agent.makeWallpaper(wish, tickets: [:]) {
                case .success(let wallpaper): made.append((item, wallpaper))
                case .failure(let failure): return failed(failure, serial: mine)
                }
                guard mine == serial, machine.isActive else { return nil }
            }
            // A scene: the scene hosts of the displays that are held end first (one host at a
            // time on this Mac). A `set`, a playlist change or a fade that is loading for a
            // display finishes first (review of increment 7: its host would otherwise load next
            // to the screensaver's and sit there for the scene idle time); it is held for the
            // screensaver by then and ends its host as soon as it has loaded
            // (DisplaySession.endHostHeldForScreensaver).
            if made.contains(where: { if case .scene = $0.wallpaper.content { return true } else { return false } }) {
                await agent.waitForSetRequests()
                guard mine == serial, machine.isActive else { return nil }
                for session in agent.sessions.values.sorted(by: { $0.displayID < $1.displayID })
                where session.panes.allSatisfy({ heldDisplays.contains($0.id) }) {
                    if await session.releaseSceneHost() {
                        log.write("display \(session.displayID): its scene host was ended for the screensaver; a picture of its last frame stays")
                    } else if session.current != nil, session.renderer?.kind == "scene" {
                        log.write("display \(session.displayID): its scene runs no host now (it was ended before); its picture stays")
                    }
                }
                guard mine == serial, machine.isActive else { return nil }
            }
            // One session per display (increment 7: per display whatever the layout, the parts of
            // the split test hook included); only the first display's copy plays the sound.
            for (index, entry) in itemDisplays.enumerated() {
                guard let wallpaper = made.first(where: { $0.item == entry.item })?.wallpaper else { continue }
                let display = entry.display
                let session = makeSession(for: display, agent: agent)
                sessions[display.id] = session
                if index > 0 { await session.setSilenced(true) }
                if let failure = await session.start(wallpaper, ticket: nil) {
                    guard mine == serial else { return nil }
                    return failed(failure.prefixed("display \(display.id): "), serial: mine)
                }
                guard mine == serial, machine.isActive else { return nil }
                // A wallpaper that fails while it shows (after its rebuilds) ends the screensaver.
                session.onWallpaperLost = { [weak self] _, failure in
                    guard let self, mine == self.serial else { return }
                    self.lastError = failure
                    self.log.write("screensaver: its wallpaper was lost on display \(display.id): \(failure.message)")
                    self.end(.failed)
                }
            }
            log.write("screensaver: shows " + made.map(\.item.path).joined(separator: ", ") + " on \(sessions.count) display(s)")
        }
        guard mine == serial, machine.isActive else { return nil }
        machine.didShow()
        takeInput()
        updateTimer()
        agent.updatePointerForwarding()
        return nil
    }

    private func makeSession(for display: DisplayDescription, agent: AgentController) -> DisplaySession {
        let reasons = agent.globalPolicy.globalReasons.subtracting([.screensaver])
        let session = DisplaySession(display: display, level: presentation.level, frameRate: agent.rules.fps,
                                     sceneScale: agent.rules.effectiveSceneScale, pauseWhenCovered: false, initialReasons: reasons,
                                     ignoreOcclusion: true, log: log, role: "Screensaver", screensaverLook: look,
                                     makeRenderer: agent.rendererFactory())
        session.setQuality(agent.rules.quality)
        // «Вывод звука» off, or another program plays and `whenOtherAudio` mutes: the
        // screensaver's own wallpaper is made silenced (AgentController.evaluatePlaybackRules
        // tells it when that changes while it shows).
        if !agent.screensaverSilencedBy.isEmpty {
            session.setRuleSilenced(true, because: agent.screensaverSilencedBy.joined(separator: ", "))
        }
        session.setAudioFeed(agent.audioHub.feed)
        session.onPlaybackChange = { [weak agent] in agent?.updatePointerForwarding() }
        return session
    }

    private func failed(_ failure: Failure, serial mine: Int) -> Failure? {
        guard mine == serial else { return nil }
        lastError = failure
        log.write("screensaver: its wallpaper could not be shown: \(failure.message)")
        end(.failed)
        return failure
    }

    /// The displays' own wallpapers are held for the screensaver's own wallpaper, or play on
    /// (round 3: only those of the displays that show an item; all of them is what it was).
    private func setOwnHeld(_ displays: Set<CGDirectDisplayID>) {
        guard displays != heldDisplays, let agent else { return }
        let before = heldDisplays
        heldDisplays = displays
        let every = Set(agent.displays.map(\.id))
        let wasAll = !before.isEmpty && every.isSubset(of: before)
        let isAll = !displays.isEmpty && every.isSubset(of: displays)
        // Every display: also the displays that appear meanwhile are held (the policy's global reason).
        if wasAll != isAll { agent.globalPolicy.handle(.screensaver(showing: isAll)) }
        for session in agent.sessions.values {
            let held = session.panes.contains { displays.contains($0.id) }
            let was = session.panes.contains { before.contains($0.id) }
            if held != was { session.apply(.screensaver(showing: held)) }
        }
    }

    /// Ends it, when it shows (or is being prepared).
    func end(_ reason: ScreensaverEnd) {
        guard machine.isActive else { return }
        serial += 1
        let mine = serial
        machine.didEnd(reason)
        watchdog.disarm()
        log.write("screensaver: ended (\(reason.rawValue))")
        giveInputBack()
        let lowered = !raisedSessions.isEmpty
        for session in raisedSessions { session.lower() }
        raisedSessions = []
        shows = nil
        // The windows are behind the applications again: the rules look at what is in front.
        if lowered { agent?.evaluatePlaybackRules(reason: "the screensaver ended") }
        let ending = Array(sessions.values)
        sessions = [:]
        for session in ending { session.surface.hide() }
        updateTimer()
        let previous = endTask
        endTask = Task { @MainActor in
            await previous?.value
            // Its scene hosts are gone before the displays' own come back.
            for session in ending { await session.releaseAndEnd() }
            // Their windows go now, not at the next event (AgentController.letClosedWindowsGo).
            if !ending.isEmpty { AgentController.letClosedWindowsGo() }
            guard mine == self.serial else { return }
            self.setOwnHeld([])
            self.agent?.updatePointerForwarding()
        }
    }

    /// The end that is under way: its sessions' renderers are being ended (a scene host is
    /// waited for).
    private var endTask: Task<Void, Never>?

    /// Returns when every screensaver that ended has let go of its renderers and scene hosts
    /// (a layout change and a span laid out again wait for it before they load anything).
    func waitUntilEnded() async {
        while let task = endTask {
            await task.value
            if endTask == task { endTask = nil }
        }
    }

    // MARK: Effects on the owner's screen (never in a test agent)

    /// May anything be done to the owner's screen, keyboard, cursor or front application?
    private var mayTouchTheOwnersScreen: Bool { !hiddenWindows && !presentation.hidden }

    private func readFrontApplication() {
        frontApplication = nil
        guard mayTouchTheOwnersScreen, presentation.returnsFront else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != getpid() { frontApplication = front }
    }

    /// The keyboard and the cursor: the agent becomes the active application with one key window
    /// that swallows every key; the cursor is hidden.
    private func takeInput() {
        guard mayTouchTheOwnersScreen else { return }
        if presentation.activates {
            let window = (sessions.values.sorted { $0.displayID < $1.displayID }.first ?? raisedSessions.first)?.surface.window
            NSApp.activate(ignoringOtherApps: true)
            if let window {
                window.acceptsKeyboard = true
                window.makeKey()
                keyWindow = window
            }
            tookKeyboard = true
        }
        if presentation.hidesCursor, !cursorHidden {
            NSCursor.hide()
            cursorHidden = true
        }
    }

    /// The cursor shows again, the key window lets go, and the application that was in front
    /// gets the front back.
    private func giveInputBack() {
        guard mayTouchTheOwnersScreen else { return }
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
        if let keyWindow {
            keyWindow.acceptsKeyboard = false
            keyWindow.resignKey()
            self.keyWindow = nil
        }
        if tookKeyboard {
            tookKeyboard = false
            if let front = frontApplication, !front.isTerminated {
                NSApp.yieldActivation(to: front)
                front.activate(from: NSRunningApplication.current, options: [])
                log.write("screensaver: the front goes back to \(front.localizedName ?? "pid \(front.processIdentifier)")")
            } else {
                NSApp.deactivate()
            }
        }
        frontApplication = nil
    }

    // MARK: Status

    func status() -> ScreensaverStatus {
        let seconds = idle.idleSeconds() ?? 0
        let active = machine.isActive
        let block = active ? nil : self.block()
        var status = ScreensaverStatus(settings: settings, active: active, idleSeconds: (seconds * 10).rounded() / 10,
                                       startsIn: machine.startsIn(idle: seconds, settings: settings, block: block).map { ($0 * 10).rounded() / 10 },
                                       blockedBy: block, intendedLevel: presentation.intendedLevel, hiddenTestWindows: presentation.hidden,
                                       idleSource: idle.sourceName, mediaSource: assertions.sourceName)
        status.starts = machine.starts
        status.ends = machine.ends
        status.endedBy = machine.lastEnd?.rawValue
        status.tookKeyboard = tookKeyboard
        status.cursorHidden = cursorHidden
        status.error = lastError?.message
        status.errorCode = lastError?.code.rawValue
        if block == .media { status.mediaHeldBy = Array(Set(mediaHolders().map(\.process))).sorted() }
        if machine.waitsForInput(idle: seconds, settings: settings), !active, block == nil { status.waitsForInput = true }
        if active {
            status.starting = machine.phase == .starting
            status.startedBy = machine.byRequest ? "request" : "idle"
            status.shows = shows
            if !sessions.isEmpty, let silencing = agent?.screensaverSilencedBy, !silencing.isEmpty { status.silencedBy = silencing }
            status.level = presentation.level
            let shown = (raisedSessions + sessions.values).sorted { $0.displayID < $1.displayID }
            status.windows = shown.flatMap { session in
                session.windows.map { ScreensaverWindow(display: $0.display, windowNumber: $0.number, level: session.windowLevel) }
            }
        }
        return status
    }

    // MARK: Test hooks

    /// `idle` (`seconds`, or `real` true), `media` (`held` true, false, a process name, or
    /// "real"), `system-screen-saver` (`running` true, false or "real"). Nil when the hook is not one
    /// of these.
    func testHook(_ hook: String, _ values: [String: ControlValue]) -> Failure?? {
        switch hook {
        case "idle":
            if case .bool(true)? = values["real"] {
                idle = systemIdle
                return .some(nil)
            }
            guard case .number(let seconds)? = values["seconds"], seconds.isFinite, seconds >= 0 else {
                return .some(Failure(.badRequest, "\"idle\" needs \"seconds\" (the idle time now, 0 or more), or \"real\": true"))
            }
            if let fake = idle as? FakeIdleTime { fake.set(seconds: seconds) } else { idle = FakeIdleTime(seconds: seconds) }
            tick()
            return .some(nil)
        case "media":
            switch values["held"] {
            case .string("real")?: assertions = systemAssertions
            case .bool(let held)?: assertions = FakeDisplaySleepAssertions(held: held ? "test-player" : nil)
            case .string(let name)?: assertions = FakeDisplaySleepAssertions(held: name)
            default: return .some(Failure(.badRequest, "\"media\" needs \"held\": true, false, a process name or \"real\""))
            }
            return .some(nil)
        case "system-screen-saver":
            switch values["running"] {
            case .bool(let running)?:
                fakeSystemScreenSaver = running
                if running { end(.systemScreenSaver) }
            case .string("real")?: fakeSystemScreenSaver = nil
            default: return .some(Failure(.badRequest, "\"system-screen-saver\" needs \"running\": true, false or \"real\""))
            }
            return .some(nil)
        default:
            return nil
        }
    }
}

/// Runs `ScreensaverWatchdogLogic` on a queue of its own while the screensaver shows on the
/// owner's screen; a test agent with hidden windows never arms it. It reads the system's idle time
/// four times a second and ends the process (exit status 70, so that launchd starts the agent again)
/// when an input came `ScreensaverWatchdogLogic.limit` seconds ago and the main thread has still not
/// ended the screensaver. It writes one line to the standard error (the launchd log of the job)
/// first; the agent's own log belongs to the main thread.
final class ScreensaverWatchdog: @unchecked Sendable {
    private let queue = DispatchQueue(label: "driftglass.screensaver.watchdog", qos: .userInteractive)
    private let lock = NSLock()
    /// Under `lock`; nil while disarmed.
    private var logic: ScreensaverWatchdogLogic?
    /// Only on `queue`.
    private var timer: DispatchSourceTimer?
    /// Only on `queue`: an instance of its own, not the one of the main thread.
    private let idle = SystemIdleTime()

    func arm() {
        lock.withLock { logic = ScreensaverWatchdogLogic(startedAt: MonotonicClock.seconds()) }
        queue.async { [self] in
            guard timer == nil else { return }
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
            source.setEventHandler { [weak self] in self?.tick() }
            timer = source
            source.resume()
        }
    }

    func disarm() {
        lock.withLock { logic = nil }
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    private func tick() {
        guard let seconds = idle.idleSeconds() else { return }
        let now = MonotonicClock.seconds()
        let mustEnd: Bool = lock.withLock {
            guard var current = logic else { return false }
            let end = current.step(now: now, idle: seconds)
            logic = current
            return end
        }
        guard mustEnd else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) driftglass-agent: screensaver watchdog: an input came "
            + "\(Int(ScreensaverWatchdogLogic.limit)) s ago and the screensaver still shows (the main thread does not answer); "
            + "the agent ends so that the screen is not left covered, and launchd starts it again\n"
        FileHandle.standardError.write(Data(line.utf8))
        _exit(70)
    }
}
