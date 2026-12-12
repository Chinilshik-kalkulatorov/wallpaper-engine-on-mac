import AgentCore
import AppKit

// Playlists, rules and the test hooks of the controller (docs/02-architecture.md, "Increment 4
// contract", sections "Playlists" and "Rules"). The pure parts (order, schedule, rules) are in
// AgentCore (`PlaylistRunner`, `PlaylistSchedule`, `AgentRules`).

extension AgentController {
    // MARK: Playlist requests

    /// `set-playlist`: carried out in the chain of `set` requests. For each display: when the
    /// item that shows is in the new list, it stays untouched and only the list and the settings
    /// change; otherwise the start item is shown (faded in when the playlist says so).
    func setPlaylist(_ spec: PlaylistSpec, display: UInt32?) async -> Failure? {
        let chosen = targets(display)
        guard !chosen.isEmpty else { return unknownDisplay(display) }
        let tickets = Tickets(uniqueKeysWithValues: chosen.map { ($0.displayID, $0.ticket(userRequest: true)) })
        return await serialized(tickets: tickets) {
            await self.installPlaylist(spec, display: display, tickets: tickets)
        }
    }

    private func installPlaylist(_ spec: PlaylistSpec, display: UInt32?, tickets: Tickets) async -> Failure? {
        let chosen = targets(display)
        guard !chosen.isEmpty else { return unknownDisplay(display) }
        guard !isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
        let now = clock.now()
        // One seed for every display, so a playlist for all displays shows the same order everywhere.
        let seed = UInt64.random(in: 0...UInt64.max)
        var work: [(session: DisplaySession, player: PlaylistPlayer, untouched: Bool)] = []
        for session in chosen {
            let id = session.displayID
            if let player = playlists[id] {
                player.lostInARow = 0
                player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
                var untouched = player.runner.replace(with: spec, at: now, timeZone: clock.timeZone)
                // The new list may count its time differently (`changeWhilePaused`).
                player.seen = counts(player, on: session)
                player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
                // Only when that item really shows.
                if untouched, session.current?.playlistKey != player.runner.showingKey { untouched = false }
                work.append((session, player, untouched))
            } else {
                let player = PlaylistPlayer(runner: PlaylistRunner(spec: spec, at: now, seed: seed, timeZone: clock.timeZone))
                player.seen = counts(player, on: session)
                player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
                playlists[id] = player
                work.append((session, player, false))
            }
        }
        // The mode `logon` steps once in each login session: not in the one it was set in.
        for entry in work { _ = entry.player.runner.noteLogin(loginSession) }
        if let uuid = display == nil ? nil : chosen.first?.uuid {
            persisted.recordPlaylist(work[0].player.runner, displayUUID: uuid)
        } else {
            // For every display (and those that appear later), each display with its own state.
            persisted.recordPlaylist(PlaylistRunner(spec: spec, at: now, seed: seed, timeZone: clock.timeZone), displayUUID: nil)
            for entry in work where entry.session.uuid != nil {
                persisted.recordPlaylist(entry.player.runner, displayUUID: entry.session.uuid)
            }
        }
        save()
        if display == nil { parkedPlaylists.removeAll() }
        restoreSkipped = nil
        var failures: [Failure] = []
        for entry in work {
            let session = entry.session, player = entry.player
            log.write("display \(session.displayID): playlist \"\(spec.name)\", \(spec.items.count) item(s), \(spec.order.rawValue), "
                + "\(spec.mode.rawValue)\(spec.interval.map { " every \($0) s" } ?? "")\(spec.mode == .daily ? " at \(spec.times.joined(separator: ", "))" : ""), "
                + "transition \(spec.transition.rawValue)" + (entry.untouched ? "; the wallpaper that shows is in the new list and stays" : ""))
            if entry.untouched {
                persistPlaylist(player, on: session)
                // The wallpaper stays; a change the new list makes due (the clock names another
                // item of it) is made in its turn, and otherwise the timer is set.
                evaluate(player, on: session)
                continue
            }
            if let failure = await showPlaylistItem(player, on: session, direction: .next, stepFirst: false,
                                                    ticket: tickets[session.displayID]) {
                failures.append(chosen.count > 1 ? failure.prefixed("display \(session.displayID): ") : failure)
            }
        }
        return Failure.joined(failures)
    }

    /// `next` and `previous`: at once, on the display named or on every display that plays a
    /// playlist. A change by the owner ends his pause, as a `set` does.
    func stepPlaylists(_ direction: PlaylistRunner.Direction, display: UInt32?) async -> Failure? {
        let chosen: [DisplaySession]
        if let display {
            guard let session = targets(display).first else { return unknownDisplay(display) }
            guard playlists[session.displayID] != nil else {
                return Failure(.noPlaylist, "no playlist plays on display \(display)")
            }
            chosen = [session]
        } else {
            chosen = targets(nil).filter { playlists[$0.displayID] != nil }
            guard !chosen.isEmpty else { return Failure(.noPlaylist, "no playlist plays on any display") }
        }
        // Round 2 of 1.0.0: a playlist whose item the clock names (the mode `daytime`) does not
        // step. With several displays, those that can step do; when none can, the request is refused.
        let steppable = chosen.filter { playlists[$0.displayID]?.runner.spec.mode != .daytime }
        guard !steppable.isEmpty else {
            return Failure(.noPlaylistStep, "the playlist follows the time of day (mode \"daytime\"): the clock names its wallpaper, "
                + "and \(direction.rawValue) has nowhere to go")
        }
        let chosenToStep = steppable
        var failures: [Failure] = []
        for session in chosenToStep {
            if let failure = await changePlaylist(on: session, direction: direction, userRequest: true) {
                failures.append(chosenToStep.count > 1 ? failure.prefixed("display \(session.displayID): ") : failure)
            }
        }
        return Failure.joined(failures)
    }

    /// Whether the time of a display's playlist counts now: its wallpaper is seen, or the
    /// playlist changes while paused too (`changeWhilePaused`).
    func counts(_ player: PlaylistPlayer, on session: DisplaySession) -> Bool {
        session.isSeen || player.runner.spec.changeWhilePaused
    }

    /// True when the video that shows has played to its end since the playlist showed it
    /// (`changeOnVideoEnd`, mode `timer`): the item is left then, whatever the timer says.
    func videoEnded(_ player: PlaylistPlayer, on session: DisplaySession) -> Bool {
        guard player.runner.spec.changeOnVideoEnd, player.runner.spec.mode == .timer, player.runner.showing,
              let current = session.current, current.item.kind == .video,
              current.playlistKey == player.runner.showingKey else { return false }
        return session.loopCount > player.loopsWhenShown
    }

    /// One change of a display's playlist, in the chain of `set` requests. A change that fell due
    /// (`userRequest` false) is made only when it is still due when its turn comes.
    func changePlaylist(on session: DisplaySession, direction: PlaylistRunner.Direction, userRequest: Bool) async -> Failure? {
        let id = session.displayID
        guard let player = playlists[id] else { return Failure(.noPlaylist, "no playlist plays on display \(id)") }
        let ticket = session.ticket(userRequest: userRequest)
        return await serialized(tickets: [id: ticket]) {
            if !userRequest { player.changeQueued = false }
            guard self.playlists[id] === player, self.sessions[id] === session else {
                return Failure(.cancelled, "the playlist was replaced or ended before it could change")
            }
            player.lostInARow = 0
            if !userRequest {
                let now = self.clock.now()
                player.runner.schedule.observe(at: now, seen: player.seen, timeZone: self.clock.timeZone)
                guard player.seen, player.runner.isDue(at: now, timeZone: self.clock.timeZone) || self.videoEnded(player, on: session) else {
                    self.schedulePlaylist(player, on: session)
                    return nil
                }
            }
            return await self.showPlaylistItem(player, on: session, direction: direction, stepFirst: true, ticket: ticket,
                                               followClock: !userRequest)
        }
    }

    /// Shows the playlist's current item (after one step in `direction` when `stepFirst`). An
    /// item that cannot be shown is skipped with its code and text in the failures, and the next
    /// one in the same direction is tried, until one shows or every item failed once in a row.
    /// Then the display shows the error (the system wallpaper) and the playlist waits for the
    /// next change time. Must run in the chain of `set` requests.
    ///
    /// `keepSchedule`: the time until the next change goes on as it was (a playlist that comes
    /// back after a restart or with its display); otherwise it starts again with this change.
    ///
    /// `followClock` (round 2 of 1.0.0): in the modes that follow the clock (`daytime`,
    /// `weekday`) the step goes to the item the clock names instead of the neighbour.
    func showPlaylistItem(_ player: PlaylistPlayer, on session: DisplaySession, direction: PlaylistRunner.Direction,
                          stepFirst: Bool, ticket: PlaybackDirector.SetTicket?, keepSchedule: Bool = false,
                          followClock: Bool = false) async -> Failure? {
        let id = session.displayID
        player.changing = true
        // A wallpaper that stayed after a fade that could not be shown goes on only when the
        // change is over, not between two items that are tried (DisplaySession.finishChange).
        defer {
            player.changing = false
            session.finishChange()
        }
        player.cancelTimer()
        player.runner.schedule.observe(at: clock.now(), seen: player.seen, timeZone: clock.timeZone)
        if stepFirst {
            if !(followClock && player.runner.followClock(at: clock.now(), timeZone: clock.timeZone)) { player.runner.step(direction) }
        }
        let ticket = ticket ?? session.ticket(userRequest: false)
        var shown = false
        var firstFailure: Failure?
        for _ in 0..<player.runner.count {
            guard playlists[id] === player, sessions[id] === session, !isShuttingDown else {
                return Failure(.cancelled, "the playlist was replaced or ended while it changed")
            }
            if session.wasStopped(since: ticket) { return Self.withdrawnMessage }
            // Saved before the item is tried: an item that crashes the agent is where a restart
            // begins, and the restore guard stops that after two crashes (README, "Playlists").
            persistPlaylist(player, on: session)
            let item = player.runner.currentItem
            // The item that shows already (the wallpaper of a fade that could not begin is
            // still there, or the list came round to it): it stays as it is.
            if let current = session.current, current.playlistKey == item.key, session.renderer != nil || session.unloaded != nil {
                player.runner.shown()
                player.loopsWhenShown = session.loopCount
                shown = true
                log.write("display \(id): playlist \"\(player.runner.spec.name)\": item \(player.runner.current) (\(item.key)) shows already")
                break
            }
            let wish = SetWish(path: item.path, muted: item.muted, properties: item.properties, allowNetwork: item.allowNetwork,
                               engine: item.engine, options: item.options, restoring: false, lenient: true,
                               presetRoot: item.presetRoot)
            var failure: Failure?
            switch await makeWallpaper(wish, tickets: [id: ticket]) {
            case .failure(let refused):
                failure = refused
            case .success(var wallpaper):
                wallpaper.playlistKey = item.key
                guard playlists[id] === player, sessions[id] === session else {
                    return Failure(.cancelled, "the playlist was replaced or ended while it changed")
                }
                failure = await session.start(wallpaper, ticket: ticket, fade: player.runner.spec.fadeSeconds)
            }
            guard let failure else {
                player.runner.shown()
                player.shownSince = clock.now().monotonic
                player.loopsWhenShown = session.loopCount
                shown = true
                log.write("display \(id): playlist \"\(player.runner.spec.name)\": item \(player.runner.current) (\(item.key)) shows")
                break
            }
            if failure.code == .cancelled, playlists[id] !== player || session.wasStopped(since: ticket) { return failure }
            log.write("display \(id): playlist \"\(player.runner.spec.name)\": item \(player.runner.current) (\(item.key)) skipped [\(failure.code.rawValue)]: \(failure.message)")
            player.runner.failed(code: failure.code.rawValue, error: failure.message)
            if firstFailure == nil { firstFailure = failure }
            if player.runner.roundFailed { break }
            player.runner.step(direction)
        }
        let now = clock.now()
        if !keepSchedule { player.runner.schedule.restart(at: now, timeZone: clock.timeZone) }
        let failure: Failure?
        if shown {
            failure = nil
        } else {
            let texts = player.runner.failures.map { "\($0.key): \($0.error)" }.joined(separator: "; ")
            let message = "no item of the playlist «\(player.runner.spec.name)» could be shown (\(texts)); "
                + "the playlist tries again at its next change"
            player.runner.lost()
            session.showError(message, code: firstFailure?.code ?? .rendererFailed)
            failure = Failure(firstFailure?.code ?? .rendererFailed, message)
        }
        player.seen = counts(player, on: session)
        player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
        persistPlaylist(player, on: session)
        // The change is over: the timer may be set (and a change that fell due meanwhile made).
        player.changing = false
        evaluate(player, on: session)
        return failure
    }

    /// The display lost the item that showed on its own account: it gave up after the rebuild
    /// limit, or a rebuild or a reload failed (`DisplaySession.onWallpaperLost`). The item is
    /// recorded in `failures` like one that could not be shown, `key` is absent, and the next
    /// item is shown in the chain of `set` requests. When every item was lost one after another
    /// (each showed and then failed) the playlist stops skipping and waits for its next change,
    /// as after a round in which nothing showed, so that crashing items cannot loop.
    func wallpaperLost(on session: DisplaySession, key: String?, failure: Failure) {
        let id = session.displayID
        guard let player = playlists[id], let key, player.runner.showingKey == key else { return }
        let now = clock.now()
        // An item that showed for a long while before it was lost does not count as one of a run.
        if let since = player.shownSince, now.monotonic - since > Self.lostRunWindow { player.lostInARow = 0 }
        player.shownSince = nil
        player.runner.lostAfterShowing(code: failure.code.rawValue, error: failure.message)
        player.lostInARow += 1
        player.seen = counts(player, on: session)
        player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
        persistPlaylist(player, on: session)
        guard player.lostInARow < player.runner.count else {
            log.write("display \(id): playlist \"\(player.runner.spec.name)\": item \(player.runner.current) (\(key)) was lost "
                + "[\(failure.code.rawValue)], and so was every item before it; the playlist waits for its next change")
            evaluate(player, on: session)
            return
        }
        log.write("display \(id): playlist \"\(player.runner.spec.name)\": item \(player.runner.current) (\(key)) was lost "
            + "[\(failure.code.rawValue)]: \(failure.message); the next item is shown")
        let ticket = session.ticket(userRequest: false)
        Task {
            let error = await self.serialized(tickets: [id: ticket]) {
                // Not when something else showed meanwhile (the owner's `next`, a new list).
                guard self.playlists[id] === player, self.sessions[id] === session, session.current == nil,
                      !player.runner.showing else { return nil as Failure? }
                return await self.showPlaylistItem(player, on: session, direction: .next, stepFirst: true, ticket: ticket)
            }
            if let error { self.log.write("display \(id): the playlist could not show an item after a loss: \(error.message)") }
        }
    }

    /// A lost item that had shown for longer than this starts a new run of losses.
    static let lostRunWindow: Double = 600

    /// A display's playlist is over (`set` of a single wallpaper, `stop`, a new playlist does
    /// not end it: it replaces the list).
    func endPlaylist(on session: DisplaySession, because reason: String) {
        guard let player = playlists.removeValue(forKey: session.displayID) else { return }
        player.cancelTimer()
        log.write("display \(session.displayID): the playlist \"\(player.runner.spec.name)\" ended (\(reason))")
    }

    /// A playlist from the saved state (a restart) or from a display that came back: the item
    /// it was at is shown again, or, when its change fell due meanwhile (a daily time passed
    /// while the agent did not run), the next one, so that the change happens once and is not
    /// a second load right after the first.
    ///
    /// `atStart` (round 2 of 1.0.0): the agent starts. A playlist with `beginFirst` begins with
    /// its first item; one of the mode `logon` steps once when this is another login session
    /// than the one it last acted in. In the modes that follow the clock the clock's item shows.
    func resumePlaylist(_ runner: PlaylistRunner, on session: DisplaySession, atStart: Bool = false) {
        let id = session.displayID
        let player = PlaylistPlayer(runner: runner)
        playlists[id] = player
        let now = clock.now()
        // It did not play while it was kept: that time is not time it was seen (`playPlaylist`).
        player.runner.schedule.rest()
        player.runner.schedule.observe(at: now, seen: false, timeZone: clock.timeZone)
        var due = player.runner.isDue(at: now, timeZone: clock.timeZone)
        if atStart {
            let newLogin = player.runner.noteLogin(loginSession)
            if player.runner.beginAtStart() {
                // The first item, as it is: no step.
                due = false
                log.write("display \(id): the playlist \"\(runner.spec.name)\" begins with its first item (beginFirst)")
            } else if newLogin {
                due = true
                log.write("display \(id): the playlist \"\(runner.spec.name)\" steps once: the first start after a login (mode logon)")
            }
        }
        // A restore is not a wish of the owner: it does not end a pause request.
        let ticket = session.ticket(userRequest: false)
        Task {
            let error = await self.serialized(tickets: [id: ticket]) {
                await self.screensaver?.waitUntilEnded()
                guard self.playlists[id] === player, self.sessions[id] === session else { return nil as Failure? }
                return await self.showPlaylistItem(player, on: session, direction: .next, stepFirst: due, ticket: ticket,
                                                   keepSchedule: !due, followClock: true)
            }
            if let error { self.log.write("display \(id): the playlist could not show an item: \(error.message)") }
        }
    }

    /// Saves the state of a display's playlist (position, failures, schedule).
    func persistPlaylist(_ player: PlaylistPlayer, on session: DisplaySession) {
        persisted.recordPlaylistState(player.runner, displayUUID: session.uuid)
        save()
    }

    // MARK: Time

    /// The wallpaper of a display became seen or stopped being seen: the time of its playlist
    /// counts from now, or stops; a change that fell due meanwhile happens now.
    func seenChanged(on session: DisplaySession, seen: Bool) {
        guard let player = playlists[session.displayID] else { return }
        // The time seen up to now is added, and counts from now on only when `seen` (or always,
        // for a playlist that changes while paused).
        let seen = seen || player.runner.spec.changeWhilePaused
        player.seen = seen
        player.runner.schedule.observe(at: clock.now(), seen: seen, timeZone: clock.timeZone)
        if !seen {
            // The time seen so far survives a crash.
            persistPlaylist(player, on: session)
        }
        evaluate(player, on: session)
    }

    /// Looks at every playlist (the clock or the time zone was set, a test moved the clock).
    func evaluatePlaylists(reason: String) {
        for (id, player) in playlists {
            guard let session = sessions[id] else { continue }
            player.runner.schedule.observe(at: clock.now(), seen: player.seen, timeZone: clock.timeZone)
            evaluate(player, on: session)
        }
    }

    /// Changes the playlist when its change is due and its wallpaper is seen; otherwise sets the
    /// timer for the moment it falls due (only while seen: a held display needs none).
    func evaluate(_ player: PlaylistPlayer, on session: DisplaySession) {
        guard !player.changing, !player.changeQueued else { return }
        if player.seen, player.runner.isDue(at: clock.now(), timeZone: clock.timeZone) || videoEnded(player, on: session) {
            player.cancelTimer()
            player.changeQueued = true
            log.write("display \(session.displayID): playlist \"\(player.runner.spec.name)\": the change is due")
            Task {
                if let error = await self.changePlaylist(on: session, direction: .next, userRequest: false) {
                    self.log.write("display \(session.displayID): the playlist change failed: \(error.message)")
                }
            }
            return
        }
        schedulePlaylist(player, on: session)
    }

    /// One timer per playlist, set for the moment its change falls due while the wallpaper is
    /// seen (at most 15 minutes ahead, so a clock that drifts is looked at again). None while it
    /// is not seen, in `manual`, and with the test clock (the test hook evaluates instead).
    func schedulePlaylist(_ player: PlaylistPlayer, on session: DisplaySession) {
        player.cancelTimer()
        guard !clock.isManual, !player.changing, player.seen else { return }
        var wait = player.runner.wakeUp(at: clock.now(), counting: player.seen, timeZone: clock.timeZone)
        // `changeOnVideoEnd`: the agent looks again when the video that shows is about to end.
        if player.runner.spec.changeOnVideoEnd, player.runner.spec.mode == .timer, let left = session.secondsToVideoEnd {
            wait = min(wait ?? left, left)
        }
        guard let wait else { return }
        let seconds = min(max(wait, 0.05), 900)
        let id = session.displayID
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self, weak player] _ in
            MainActor.assumeIsolated {
                guard let self, let player, self.playlists[id] === player, let session = self.sessions[id] else { return }
                player.timer = nil
                player.runner.schedule.observe(at: self.clock.now(), seen: player.seen, timeZone: self.clock.timeZone)
                self.evaluate(player, on: session)
            }
        }
        timer.tolerance = min(1, seconds / 10)
        RunLoop.main.add(timer, forMode: .common)
        player.timer = timer
    }

    // MARK: Rules

    func describe(_ rules: AgentRules) -> String {
        AgentRules.names.filter { $0 != "pauseWhenCovered" }.map { "\($0) \(rules.text(of: $0))" }.joined(separator: ", ")
    }

    /// `set-rules`: the names given change, are saved and apply at once to what shows and to
    /// everything set later.
    func setRules(_ changes: RuleChanges) async -> Failure? {
        let before = rules
        let after = changes.applied(to: rules)
        rules = after
        persisted.rules = after
        save()
        let changed = after.differences(from: before)
        log.write("rules: \(describe(after))" + (changed.isEmpty ? " (nothing changed)" : " (changed: \(changed.joined(separator: ", ")))"))
        guard !changed.isEmpty else { return nil }
        applyPowerRules()
        for session in sessions.values.sorted(by: { $0.displayID < $1.displayID }) {
            await session.setRules(frameRate: after.fps, sceneScale: after.effectiveSceneScale, coverAction: after.whenCovered,
                                   quality: after.quality)
        }
        // The rule `audio`: capture stops at once when it is off.
        audioHub.setRule(after.audio)
        audioHub.setCapture(gain: after.audioGain, threshold: after.audioThreshold)
        // The playback rules: what holds, what mutes and what stops, from now on.
        updateRuleSources()
        evaluatePlaybackRules(reason: "set-rules")
        // 1.1.1, the rule `hideIcons`: the windows go above the icons, or back behind them.
        if changed.contains("hideIcons") { applyIconCover() }
        // The rule `clicks`: the monitor for the mouse button goes, or comes, at once.
        updatePointerForwarding()
        return nil
    }

    func powerChanged(_ state: PowerState) {
        log.write("power: on battery \(state.onBattery), Low Power Mode \(state.lowPowerMode)")
        applyPowerRules()
    }

    /// The pause reasons `battery` and `low-power` from the rules and the power state now.
    func applyPowerRules() {
        let reasons = rules.powerReasons(powerMonitor.state)
        broadcast(.power(battery: reasons.contains(.battery), lowPower: reasons.contains(.lowPower)))
    }

    // MARK: Test hooks

    /// `{"request":"test-hook","hook":...}`, only with `DRIFTGLASS_TEST_HOOKS=1`:
    ///
    /// - `clock` with `advance` (seconds pass on both clocks, as in sleep too), `shiftWall`
    ///   (the wall clock is set by that much) or `timeZone` (an identifier, or "system"): the
    ///   manual clock of `DRIFTGLASS_TEST_CLOCK=manual`; the playlists are looked at afterwards;
    /// - `sleep`, `wake`: the system's sleep and wake notifications;
    /// - `occlusion` with `covered` true, false or "real" (and `display`): the window counts as
    ///   covered or not;
    /// - `power` with `battery` and `lowPower` (true or false): the power state of
    ///   `DRIFTGLASS_TEST_POWER`;
    /// - `display-removed`, `display-added` with `display`: the display goes away or comes back,
    ///   through the same code as a real change;
    /// - `menu`: the entries of the menu-bar item, in the reply's `menu`; `menu-click` with
    ///   `action`: what that entry does ("open-app" says what it would open and opens nothing);
    /// - `click` with `x` and `y` (points from the top left corner of the display `display`, or
    ///   of the first display): hands the agent the left mouse button at that place of the
    ///   screen as if the monitor had reported it. `phase` is "click" (the default: a press and,
    ///   `hold` seconds later (default 0.05), its release), "down" or "up". `desktop` says what
    ///   the press landed on: true (the desktop), false (a window), or "real" (the default: the
    ///   window server's list decides, as for a click of the monitor). No event is posted to
    ///   the system. The pointer counts as being at that place from then on (as it is for a
    ///   real click), until the hook `pointer` says otherwise;
    /// - `pointer` with `x` and `y` (as for `click`): the pointer counts as being there, for the
    ///   positions that are forwarded to a wallpaper; with `real` true it is where it really is
    ///   again.
    func performTestHook(_ hook: String, _ values: [String: ControlValue]) async -> (failure: Failure?, menu: [MenuEntry]?) {
        func number(_ name: String) -> Double? {
            if case .number(let value)? = values[name] { return value }
            return nil
        }
        func flag(_ name: String) -> Bool? {
            if case .bool(let value)? = values[name] { return value }
            return nil
        }
        func text(_ name: String) -> String? {
            if case .string(let value)? = values[name] { return value }
            return nil
        }
        let display = number("display").map { CGDirectDisplayID($0) }
        switch hook {
        case "clock":
            guard clock.isManual else { return (Failure(.badRequest, "the clock is the system's (\(PlaylistClock.testVariable)=manual is not set)"), nil) }
            if let seconds = number("advance") { clock.advance(seconds) }
            if let seconds = number("shiftWall") { clock.shiftWall(seconds) }
            if let zone = text("timeZone") {
                guard zone == "system" || TimeZone(identifier: zone) != nil else { return (Failure(.badRequest, "unknown time zone \(zone)"), nil) }
                clock.setTimeZone(zone == "system" ? nil : TimeZone(identifier: zone))
            }
            evaluatePlaylists(reason: "test clock")
            // A mute by rule is taken back by the same clock.
            evaluatePlaybackRules(reason: "test clock")
            return (nil, nil)
        case "sleep":
            broadcast(.systemWillSleep)
            return (nil, nil)
        case "wake":
            broadcast(.systemDidWake)
            evaluatePlaylists(reason: "wake")
            return (nil, nil)
        case "occlusion":
            let chosen = targets(display)
            guard !chosen.isEmpty else { return (unknownDisplay(display), nil) }
            let covered: Bool?
            switch values["covered"] {
            case .bool(let value)?: covered = value
            case .string("real")?: covered = nil
            default: return (Failure(.badRequest, "\"covered\" takes true, false or \"real\""), nil)
            }
            for session in chosen { session.fakeCovered = covered }
            // As a real change of the cover does (`occlusionChanged`).
            evaluatePlaybackRules(reason: "test hook")
            return (nil, nil)
        case "power":
            guard powerMonitor.isFaked else { return (Failure(.badRequest, "the power state is the system's (\(PowerState.testVariable) is not set)"), nil) }
            var state = powerMonitor.state
            if let battery = flag("battery") { state.onBattery = battery }
            if let lowPower = flag("lowPower") { state.lowPowerMode = lowPower }
            powerMonitor.fake(state)
            return (nil, nil)
        case "display-removed":
            guard let display, displays.contains(where: { $0.id == display }) else { return (unknownDisplay(display), nil) }
            testDetachedDisplays.insert(display)
            // The same code as a real change, at once (no wait for quiet).
            reconcileScreens(reason: "test hook")
            return (nil, nil)
        case "display-added":
            guard let display, testDetachedDisplays.remove(display) != nil else {
                return (Failure(.badRequest, "display \(display.map(String.init) ?? "?") was not taken away by the hook"), nil)
            }
            reconcileScreens(reason: "test hook")
            guard displays.contains(where: { $0.id == display }) else {
                return (Failure(.noDisplay, "display \(display) is not attached"), nil)
            }
            return (nil, nil)
        case "click":
            guard let session = targets(display).first else { return (unknownDisplay(display), nil) }
            guard let x = number("x"), let y = number("y"), x.isFinite, y.isFinite else {
                return (Failure(.badRequest, "\"click\" needs \"x\" and \"y\" (points from the top left of the display)"), nil)
            }
            let desktop: Bool?
            switch values["desktop"] {
            case .bool(let value)?: desktop = value
            case .string("real")?, nil: desktop = nil
            default: return (Failure(.badRequest, "\"desktop\" takes true, false or \"real\""), nil)
            }
            let phase = text("phase") ?? "click"
            guard ["click", "down", "up"].contains(phase) else {
                return (Failure(.badRequest, "\"phase\" takes click, down or up"), nil)
            }
            let frame = frameOf(display) ?? session.display.frame.rect
            let location = NSPoint(x: frame.minX + x, y: frame.maxY - y)
            // A click is where the pointer is.
            testPointer = location
            if phase != "up" { mouseButton(down: true, atScreenLocation: location, source: .hook(desktop: desktop)) }
            if phase == "click" {
                let hold = min(max(number("hold") ?? 0.05, 0), 10)
                try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
            }
            if phase != "down" { mouseButton(down: false, atScreenLocation: location, source: .hook(desktop: desktop)) }
            return (nil, nil)
        case "pointer":
            if flag("real") == true {
                testPointer = nil
                return (nil, nil)
            }
            guard let session = targets(display).first else { return (unknownDisplay(display), nil) }
            guard let x = number("x"), let y = number("y"), x.isFinite, y.isFinite else {
                return (Failure(.badRequest, "\"pointer\" needs \"x\" and \"y\" (points from the top left of the display), or \"real\": true"), nil)
            }
            let frame = frameOf(display) ?? session.display.frame.rect
            testPointer = NSPoint(x: frame.minX + x, y: frame.maxY - y)
            return (nil, nil)
        case "menu":
            return (nil, menuEntries())
        case "menu-click":
            guard let action = text("action") else { return (Failure(.badRequest, "\"menu-click\" needs \"action\""), nil) }
            // The entries of the two submenus count too (capability `catalogue`).
            guard menuEntries().flatMap({ [$0] + ($0.children ?? []) }).contains(where: { $0.action == action && $0.enabled }) else {
                return (Failure(.badRequest, "the menu has no enabled entry \"\(action)\" now"), nil)
            }
            guard action != "quit" else { return (Failure(.badRequest, "use the quit request"), nil) }
            // Nothing is opened for a test: what the click would open goes into the reply.
            lastMenuOpening = nil
            return (await menuAction(action, opening: false), nil)
        case "menu-items":
            // Review of round 2 of 1.0.0: the menu as the menu-bar item would show it, built
            // as a real `NSMenu` with its submenus by the code the status item uses, and read
            // back from the menu's items. It belongs to no status item and is never shown.
            let menu = NSMenu()
            menu.autoenablesItems = false
            rebuild(menu)
            return (nil, Self.entries(of: menu))
        case "menu-item-click":
            // The item of that real menu, sent the way AppKit sends a click on it (its target
            // and selector). Only for the entries of the two lists of the capability
            // `catalogue`: they open nothing.
            guard let action = text("action"), action.hasPrefix("recent:") || action.hasPrefix("saved-playlist:")
                    || action.hasPrefix(StatusMenu.savedProfilePrefix) else {
                return (Failure(.badRequest, "\"menu-item-click\" needs \"action\": an entry of the menu's two lists"), nil)
            }
            let menu = NSMenu()
            menu.autoenablesItems = false
            rebuild(menu)
            guard let item = Self.item(of: menu, action: action), item.isEnabled, let selector = item.action, let target = item.target as? NSObject else {
                return (Failure(.badRequest, "the menu has no enabled item \"\(action)\" now"), nil)
            }
            _ = target.perform(selector, with: item)
            return (nil, nil)
        case "steam-processes":
            // The injected process list of the capability `steam-row`: how many `steam_osx`
            // processes count as running. A test agent never looks at the real list.
            guard let count = number("count"), count >= 0, count == count.rounded(), count <= 64 else {
                return (Failure(.badRequest, "\"steam-processes\" needs \"count\": a whole number from 0 to 64"), nil)
            }
            guard steamRow.setTestProcessCount(Int(count)) else {
                return (Failure(.badRequest, "the process list is the system's (this agent was not started with the test hooks)"), nil)
            }
            return (nil, nil)
        case "conditions":
            // Round 2 of 1.0.0: what the playback rules look at. `focused`, `fullscreen`,
            // `otherAudio` (per display with `display`, else for every display) and `windowApp`
            // take true, false or "real" (read from the system again).
            for name in ["focused", "fullscreen", "otherAudio", "windowApp"] {
                let value: Bool?
                switch values[name] {
                case nil: continue
                case .bool(let flag)?: value = flag
                case .string("real")?: value = nil
                default: return (Failure(.badRequest, "\"\(name)\" takes true, false or \"real\""), nil)
                }
                testConditions.set(name, value, display: display)
            }
            evaluatePlaybackRules(reason: "test hook")
            return (nil, nil)
        case "apps":
            // Round 3 of 1.0.0: what the application rules look at (`running`, `playingAudio`,
            // `focused`, `covered`, `fullscreen`).
            return (testHookApps(values, display: display), nil)
        case "hotkey":
            // Round 3: a hot key pressed (a test agent's stand-in registrar only); the reply's
            // `opens` says what a window action would have opened.
            return (await testHookHotkey(values), nil)
        default:
            // The screensaver's: `idle`, `media`, `system-screen-saver`.
            if let outcome = screensaver?.testHook(hook, values) { return (outcome, nil) }
            return (Failure(.badRequest, "unknown test hook \"\(hook)\""), nil)
        }
    }
}
