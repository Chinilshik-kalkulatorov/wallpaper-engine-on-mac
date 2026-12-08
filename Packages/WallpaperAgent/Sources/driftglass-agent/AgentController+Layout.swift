import AgentCore
import AppKit

// Increment 7, capability `layout` (docs/02-architecture.md, "Increment 7 contract", section
// "Agent: displays"): the layouts separate, clone and span, changes of the displays coalesced,
// and the test hook that splits the real display. The geometry is in AgentCore (Displays.swift).
//
// - `separate`: a session per display, each with its own wallpaper or playlist (as before).
// - `clone`: a session per display, each drawing its own copy of the one wallpaper or playlist;
//   a request for any display is a request for all of them, a display that appears gets what the
//   others show, and only the main display's copy plays the sound.
// - `span`: one session (id `spanID`) with a window per display; its renderer draws the bounding
//   box of all displays once and each window shows its part (video: one player with a layer per
//   display; a scene: one host at the box's pixel size with a replica of its layer per display; a
//   web page is not stretched: each display gets the page at its own size, `SpanWebRenderer`).
//
// What is saved: `PersistedState.layout`, and while it is `clone` or `span` the one wallpaper or
// playlist in `all`, with what `separate` had kept in `PersistedState.separate`.

extension AgentController {
    // MARK: Displays

    /// The displays there are now: every screen (the first one cut into parts under the split
    /// hook), without those a test took away, left to right, then top to bottom.
    func describeDisplays() -> [DisplayDescription] {
        var list: [DisplayDescription] = []
        var splitDone = false
        for screen in NSScreen.screens {
            guard let id = DisplayInfo.id(of: screen) else { continue }
            let description = DisplayInfo.describe(screen, id: id)
            if let count = splitCount, !splitDone {
                splitDone = true
                list += SplitDisplays.split(description, count: count)
            } else {
                list.append(description)
            }
        }
        return list.filter { !testDetachedDisplays.contains($0.id) }.sorted {
            $0.frame.x != $1.frame.x ? $0.frame.x < $1.frame.x : $0.frame.maxY > $1.frame.maxY
        }
    }

    /// The frame of a display, in global points.
    func frameOf(_ display: CGDirectDisplayID?) -> NSRect? {
        guard let display else { return nil }
        return displays.first { $0.id == display }?.frame.rect
    }

    /// The session of the main display (of a span: the span's), or the first one.
    func mainSession() -> DisplaySession? {
        if let span = sessions[Self.spanID] { return span }
        let sorted = sessions.values.sorted { $0.displayID < $1.displayID }
        return sorted.first { $0.display.main } ?? sorted.first
    }

    /// In `clone` only the main display's copy plays its sound.
    func updateSilencing() {
        let main = layout == .clone ? mainSession() : nil
        for session in sessions.values {
            let silenced = layout == .clone && session !== main
            guard session.silenced != silenced else { continue }
            Task { await session.setSilenced(silenced) }
        }
    }

    // MARK: Span

    /// The session of `span` for the displays there are now.
    func makeSpanSession() -> DisplaySession {
        let box = SpanGeometry.box(displays.map(\.frame))
        let drawing = SpanGeometry.drawing(box: box, displays: displays, maximumSide: spanMaximumSide)
        let description = DisplayDescription(id: Self.spanID, uuid: nil, name: "span of \(displays.count) display(s)", frame: box,
                                             backingScale: displays.map(\.backingScale).max() ?? 1, panelPixels: drawing.pixels,
                                             main: false, builtin: false, physicalID: displays.first?.physicalID)
        var reasons = globalPolicy.globalReasons
        if !ignoreDisplaySleep, !displays.isEmpty, displays.allSatisfy({ DisplayInfo.isAsleep($0.physicalID) }) { reasons.insert(.displayAsleep) }
        let session = DisplaySession(display: description, panes: displays, spanned: true, spanMaximumSide: spanMaximumSide,
                                     level: levelValue, frameRate: rules.fps, sceneScale: rules.effectiveSceneScale,
                                     pauseWhenCovered: rules.pauseWhenCovered, initialReasons: reasons, ignoreOcclusion: ignoreOcclusion,
                                     log: log, makeRenderer: rendererFactory())
        configure(session)
        log.write("span: \(displays.count) display(s) (\(displays.map { String($0.id) }.joined(separator: ", "))), box "
            + "\(Int(box.width))x\(Int(box.height)) pt at \(Int(box.x)),\(Int(box.y)), drawn at \(drawing.pixels.width)x\(drawing.pixels.height) px"
            + (drawing.scaled ? " (the box is larger than \(spanMaximumSide) px a side: drawn smaller and scaled up)" : "")
            + "; windows \(session.surface.windowNumbers.map(String.init).joined(separator: ", "))")
        return session
    }

    /// What a span that is laid out again is to show: the wallpaper the span before it showed, or
    /// its playlist with its state.
    enum SpanHandOver {
        case wallpaper(ShownWallpaper)
        case playlist(PlaylistRunner)
    }

    /// The displays changed while the layout is `span`: the span is made again for the displays
    /// there are now and shows what it showed (its playlist goes on where it was). The old
    /// session's scene host has ended before the new one's starts.
    ///
    /// What it showed is decided in the chain of `set` requests, not at the moment of the change
    /// (review of increment 7): a `set` that is still loading on the old span finishes first and
    /// counts; a span that is itself still loading when the next change comes hands on what it was
    /// given (`spanHandOver`), and so does one whose displays all went away for a moment. When
    /// nothing is known (the agent started with nothing shown in the span), the layout's saved
    /// wallpaper is shown, as a display that appears gets its saved one in the other layouts.
    func relayoutSpan(reason: String) {
        let old = sessions.removeValue(forKey: Self.spanID)
        if let old {
            if let player = playlists.removeValue(forKey: Self.spanID) {
                player.cancelTimer()
                player.runner.schedule.observe(at: clock.now(), seen: false, timeZone: clock.timeZone)
                spanHandOver = .playlist(player.runner)
                persisted.recordPlaylistState(player.runner, displayUUID: nil)
                save()
            }
            old.surface.hide()
            log.write("span: laid out again for \(displays.count) display(s) (\(reason))")
        }
        let span = displays.isEmpty ? nil : makeSpanSession()
        if let span { sessions[Self.spanID] = span }
        guard reason != "start", old != nil || span != nil else { return }
        let tickets: Tickets = span.map { [$0.displayID: $0.ticket(userRequest: false)] } ?? [:]
        let ticket = tickets[Self.spanID]
        // Until this has been through the chain the new span counts as showing what it is to show.
        if let span { expectSavedShow(on: span) }
        Task {
            defer { if let span { self.savedShowDone(on: span) } }
            let error = await self.serialized(tickets: tickets) {
                if let old {
                    // Every request before this one is done: what the old span shows now is what it showed.
                    if self.layout == .span, self.spanHandOver == nil, let shown = old.current { self.spanHandOver = .wallpaper(shown) }
                    await old.releaseAndEnd()
                    Self.letClosedWindowsGo()
                }
                // The screensaver that the change ended has let go of its scene hosts.
                await self.screensaver?.waitUntilEnded()
                // A newer change made another span: that one takes what this one was to show.
                guard let span, self.sessions[Self.spanID] === span, self.layout == .span, !self.isShuttingDown else { return nil as Failure? }
                let handOver = self.spanHandOver
                self.spanHandOver = nil
                // A request that reached the new span while this waited (a `stop`, or a `set` or a
                // playlist that was waiting in the chain before this): it has the last word.
                guard span.changeSerial == 0, self.playlists[Self.spanID] == nil, ticket.map({ !span.wasStopped(since: $0) }) ?? true else {
                    return nil
                }
                switch handOver {
                case .playlist(let runner):
                    return await self.playPlaylist(runner, on: span)
                case .wallpaper(let wallpaper):
                    return await span.start(wallpaper, ticket: ticket)
                case nil:
                    guard self.options.restore, self.restoreSkipped == nil, let entry = self.persisted.all,
                          entry.path != nil || entry.playlist != nil else { return nil }
                    self.log.write("span: it showed nothing; it gets the layout's saved wallpaper")
                    return await self.show(entry, on: span)
                }
            }
            if let error { self.log.write("span: what it showed could not be shown again: \(error.message)") }
        }
    }

    /// A display that appeared in the layout `clone` gets what the clone shows. Decided in the
    /// chain of `set` requests, not when the display appears (review of increment 7): a `set` or a
    /// playlist change that is under way for the other displays finishes first, and the new
    /// display gets its result. When no other display shows anything, a playlist the display had
    /// before it went away goes on, or the layout's saved wallpaper is shown (as at a restore).
    func showCloneCopy(on session: DisplaySession) {
        let id = session.displayID
        let ticket = session.ticket(userRequest: false)
        // Until this has been through the chain the display counts as showing the clone's wallpaper.
        expectSavedShow(on: session)
        Task {
            defer { self.savedShowDone(on: session) }
            let error = await self.serialized(tickets: [id: ticket]) {
                await self.screensaver?.waitUntilEnded()
                // Not when a request reached the display while this waited (a `stop`, or a `set`
                // or a playlist that was waiting in the chain before this one and served it too).
                guard self.sessions[id] === session, self.layout == .clone, !self.isShuttingDown,
                      session.changeSerial == 0, self.playlists[id] == nil, !session.wasStopped(since: ticket) else { return nil as Failure? }
                let others = self.sessions.values.filter { $0 !== session }.sorted { $0.displayID < $1.displayID }
                if let source = others.first(where: { self.playlists[$0.displayID] != nil }), let player = self.playlists[source.displayID] {
                    player.runner.schedule.observe(at: self.clock.now(), seen: player.seen, timeZone: self.clock.timeZone)
                    self.log.write("display \(id) appeared: it gets the playlist \"\(player.runner.spec.name)\" of the layout clone")
                    return await self.playPlaylist(player.runner, on: session)
                }
                if let wallpaper = others.lazy.compactMap(\.current).first {
                    self.log.write("display \(id) appeared: it gets the wallpaper of the layout clone")
                    return await session.start(wallpaper, ticket: ticket)
                }
                if let uuid = session.uuid, let runner = self.parkedPlaylists.removeValue(forKey: uuid) {
                    self.log.write("display \(id) came back: its playlist \"\(runner.spec.name)\" goes on at item \(runner.current)")
                    return await self.playPlaylist(runner, on: session)
                }
                guard self.options.restore, self.restoreSkipped == nil, let entry = self.persisted.all,
                      entry.path != nil || entry.playlist != nil else { return nil }
                self.log.write("display \(id) appeared: no other display shows anything; it gets the layout's saved wallpaper")
                return await self.show(entry, on: session)
            }
            if let error { self.log.write("display \(id): the wallpaper of the layout could not be shown: \(error.message)") }
        }
    }

    /// `state.span`.
    func spanState() -> SpanState? {
        guard layout == .span, let span = sessions[Self.spanID] else { return nil }
        let drawing = SpanGeometry.drawing(box: span.display.frame, displays: span.panes, maximumSide: spanMaximumSide)
        return SpanState(frame: span.display.frame, pixels: drawing.pixels, scaled: drawing.scaled, displays: span.panes.map(\.id))
    }

    // MARK: Requests

    /// In `clone` and `span` the wallpaper of one display is the wallpaper of every display: a
    /// request about it that names a display is a request for all of them (pause and resume
    /// stay with the display, which in `span` is the span). A display that is not there is
    /// refused as before.
    func sharedRequest(_ request: ControlRequest) -> Result<ControlRequest, Failure> {
        guard layout != .separate else { return .success(request) }
        func check(_ display: UInt32?) -> Failure? {
            guard let display, targets(display).isEmpty else { return nil }
            return unknownDisplay(display)
        }
        switch request {
        case .set(let path, let display, let muted, let properties, let allowNetwork, let engine, let options, let presetRoot, let fade,
                  let resetStorage):
            if let failure = check(display) { return .failure(failure) }
            return .success(.set(path: path, display: nil, muted: muted, properties: properties, allowNetwork: allowNetwork,
                                 engine: engine, options: options, presetRoot: presetRoot, fade: fade, resetStorage: resetStorage))
        case .setPlaylist(let playlist, let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.setPlaylist(playlist: playlist, display: nil))
        case .stop(let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.stop(display: nil))
        case .mute(let muted, let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.mute(muted: muted, display: nil))
        case .setProperties(let properties, let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.setProperties(properties: properties, display: nil))
        case .setOptions(let options, let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.setOptions(options: options, display: nil))
        case .next(let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.next(display: nil))
        case .previous(let display):
            if let failure = check(display) { return .failure(failure) }
            return .success(.previous(display: nil))
        default:
            return .success(request)
        }
    }

    /// `set-layout`: carried out in the chain of `set` requests; the reply comes when every
    /// display shows what the new layout gives it.
    func setLayout(_ new: DisplayLayout) async -> Failure? {
        let tickets = Tickets(uniqueKeysWithValues: sessions.values.map { ($0.displayID, $0.ticket(userRequest: false)) })
        return await serialized(tickets: tickets) {
            await self.changeLayout(to: new)
        }
    }

    /// What is kept (contract): the wallpaper or playlist of the main display becomes the one of
    /// `clone` and `span` (when the main display shows nothing, the first display that shows
    /// something); `clone` and `span` hand theirs to each other; going back to `separate` gives
    /// every display its own again. A display that already shows what it is to show keeps it as
    /// it is (no new load).
    func changeLayout(to new: DisplayLayout) async -> Failure? {
        guard !isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
        let old = layout
        guard new != old else {
            log.write("layout: \(new.rawValue) already")
            return nil
        }
        let now = clock.now()
        // The time each playlist was seen so far goes into the saved state first.
        for (id, player) in playlists {
            guard let session = sessions[id] else { continue }
            player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
            persisted.recordPlaylistState(player.runner, displayUUID: session.uuid)
        }
        let sorted = sessions.values.sorted { $0.displayID < $1.displayID }
        let source = (mainSession().flatMap { keptEntry(of: $0) == nil ? nil : $0 })
            ?? sorted.first { keptEntry(of: $0) != nil }
        if old == .separate {
            persisted.separate = SavedWallpapers(all: persisted.all, displays: persisted.displays)
            persisted.all = source.flatMap { keptEntry(of: $0) }
            persisted.displays = [:]
        } else if new == .separate {
            let saved = persisted.separate ?? SavedWallpapers(all: persisted.all, displays: [:])
            persisted.all = saved.all
            persisted.displays = saved.displays
            persisted.separate = nil
        } else {
            if let kept = source.flatMap({ keptEntry(of: $0) }) { persisted.all = kept }
            persisted.displays = [:]
        }
        persisted.layout = new == .separate ? nil : new
        layout = new
        save()
        parkedPlaylists.removeAll()
        // What a span laid out again was still to show is the layout's entry now.
        spanHandOver = nil
        // A screensaver that shows ends now, before anything of the new layout is loaded (review
        // of increment 7: it ended only when the new layout had loaded, next to its hosts). Its
        // scene hosts are waited for below, once the sessions that go have been taken out.
        screensaver?.displaysChanged()
        log.write("layout: \(old.rawValue) -> \(new.rawValue)"
            + (old == .separate ? "; the wallpaper of \(source.map { "display \($0.displayID)" } ?? "no display") is kept" : ""))

        return Failure.joined(await showSavedState(from: old, source: source, exactPosition: false, why: "the layout changed"))
    }

    /// Makes the displays show what the saved state says for the layout in force (`layout`),
    /// coming from the layout `old`: the sessions are made anew where the layout needs other
    /// ones, and a display that already shows what it is to show keeps it as it is (no new
    /// load). Used by a change of the layout and by the restore of a snapshot. Must run in the
    /// chain of `set` requests.
    ///
    /// `source`: the display whose wallpaper a change of the layout keeps (it is served first, so
    /// that it keeps its renderer). `exactPosition`: a playlist is left alone only when it also
    /// stands at the saved item (a snapshot). `leftEmpty`: displays that are to show nothing
    /// whatever the saved state holds for them (a snapshot taken while they showed nothing).
    ///
    /// Each display's entry is the one a start takes (`PersistedState.entry(forDisplayUUID:)`),
    /// in `clone` too: there the playlist for every display is in `all` as it was set, and each
    /// display's position and clock are in its own entry (review of increment 11: a snapshot
    /// restored in `clone` put the playlist back at the item it began with). Right after a
    /// change of the layout no display has an entry of its own, so every one gets `all`.
    func showSavedState(from old: DisplayLayout, source: DisplaySession?, exactPosition: Bool, why: String,
                        leftEmpty: @escaping (DisplaySession) -> Bool = { _ in false }) async -> [Failure] {
        let new = layout
        var failures: [Failure] = []
        /// One session against its saved entry: left alone, shown anew, or stopped.
        func settle(_ session: DisplaySession, _ saved: PersistedState.Entry?, several: Bool) async {
            let entry = leftEmpty(session) ? nil : saved
            if shows(entry, on: session, exactPosition: exactPosition) {
                log.write("display \(session.displayID): keeps what it shows (\(why))")
                return
            }
            endPlaylist(on: session, because: why)
            if let entry, entry.path != nil || entry.playlist != nil {
                if let failure = await show(entry, on: session) {
                    failures.append(several ? failure.prefixed("display \(session.displayID): ") : failure)
                }
            } else if session.current != nil {
                session.stop()
            }
        }
        switch new {
        case .span where old == .span && sessions[Self.spanID] != nil:
            // The span stays (a snapshot taken in `span` and restored in `span`).
            await screensaver?.waitUntilEnded()
            if let span = sessions[Self.spanID] { await settle(span, persisted.all, several: false) }
        case .span:
            // Every display's own session goes, and its scene host has ended, before the span's starts.
            let ending = sessions.values.sorted { $0.displayID < $1.displayID }
            for session in ending {
                endPlaylist(on: session, because: why)
                session.surface.hide()
            }
            sessions.removeAll()
            for session in ending { await session.releaseAndEnd() }
            if !ending.isEmpty { Self.letClosedWindowsGo() }
            await screensaver?.waitUntilEnded()
            guard !displays.isEmpty else { break }
            let span = makeSpanSession()
            sessions[Self.spanID] = span
            if let entry = persisted.all, !leftEmpty(span), let failure = await show(entry, on: span) { failures.append(failure) }
        case .clone, .separate:
            if old == .span, let span = sessions.removeValue(forKey: Self.spanID) {
                endPlaylist(on: span, because: why)
                span.surface.hide()
                await span.releaseAndEnd()
                Self.letClosedWindowsGo()
                await screensaver?.waitUntilEnded()
                for display in displays { sessions[display.id] = makeDisplaySession(display) }
            } else {
                await screensaver?.waitUntilEnded()
            }
            updateSilencing()
            // The display whose wallpaper is kept first: it keeps its renderer.
            let ordered = sessions.values.sorted { first, second in
                if (first === source) != (second === source) { return first === source }
                return first.displayID < second.displayID
            }
            for session in ordered {
                guard sessions[session.displayID] === session else { continue }
                await settle(session, persisted.entry(forDisplayUUID: session.uuid), several: sessions.count > 1)
            }
        }
        updateSilencing()
        updatePointerForwarding()
        // One that started while the new state was loading covered the sessions of before.
        screensaver?.displaysChanged()
        return failures
    }

    /// What a session shows, as a saved entry: its playlist with its state, or its wallpaper with
    /// its sound, properties, network switch, engine and options.
    func keptEntry(of session: DisplaySession) -> PersistedState.Entry? {
        if let player = playlists[session.displayID] { return PersistedState.Entry(path: nil, playlist: player.runner) }
        guard let current = session.current else { return nil }
        let overrides = current.properties.overrideValues
        let engine = current.engineRequest.flatMap { $0 == SceneEngines.automatic ? nil : $0 }
        return PersistedState.Entry(path: current.item.source.path, muted: current.muted, properties: overrides.isEmpty ? nil : overrides,
                                    allowNetwork: current.allowNetwork ? true : nil, engine: engine,
                                    options: current.optionChanges.isEmpty ? nil : current.optionChanges,
                                    presetRoot: current.presetRootRequest)
    }

    /// True when the session shows exactly what the entry says already. `exactPosition`: a
    /// playlist counts only when it also stands at the entry's item (a snapshot's restore).
    func shows(_ entry: PersistedState.Entry?, on session: DisplaySession, exactPosition: Bool = false) -> Bool {
        guard let entry, entry.path != nil || entry.playlist != nil else {
            return session.current == nil && playlists[session.displayID] == nil
        }
        if let runner = entry.playlist {
            guard let playing = playlists[session.displayID]?.runner, playing.spec == runner.spec else { return false }
            return !exactPosition || (playing.current == runner.current && playing.showing && session.current?.playlistKey == runner.showingKey)
        }
        guard let path = entry.path, playlists[session.displayID] == nil, let current = session.current, session.renderer != nil else { return false }
        return current.item.source.path == path && current.muted == entry.muted
            && current.properties.overrideValues == (entry.properties ?? [:])
            && current.optionChanges == (entry.options ?? OptionChanges())
            && (current.engineRequest ?? SceneEngines.automatic) == (entry.engine ?? SceneEngines.automatic)
            && current.allowNetwork == (entry.allowNetwork ?? false)
            && current.presetRootRequest == entry.presetRoot
    }

    /// Shows a saved entry on a session. Must run in the chain of `set` requests. Nothing is
    /// saved by it (the entry is the saved state).
    func show(_ entry: PersistedState.Entry, on session: DisplaySession) async -> Failure? {
        if let runner = entry.playlist {
            return await playPlaylist(runner, on: session)
        }
        guard let path = entry.path else { return nil }
        let id = session.displayID
        let ticket = session.ticket(userRequest: false)
        let wanted = SetWish(path: path, muted: entry.muted, properties: entry.properties ?? [:], allowNetwork: entry.allowNetwork ?? false,
                             engine: entry.engine ?? SceneEngines.automatic, options: entry.options ?? OptionChanges(), restoring: true,
                             presetRoot: entry.presetRoot)
        return await setWallpaper(wanted, display: id, tickets: [id: ticket])
    }

    /// A playlist with its saved state on a session, as `resumePlaylist` does, but in the chain
    /// of `set` requests already.
    ///
    /// The runner was kept somewhere while it did not play (the saved state, a snapshot, what
    /// `separate` holds during another layout, a display that was away): that time is not time
    /// it was seen, however the copy was left (`PlaylistSchedule.rest`).
    func playPlaylist(_ runner: PlaylistRunner, on session: DisplaySession) async -> Failure? {
        let id = session.displayID
        let player = PlaylistPlayer(runner: runner)
        playlists[id] = player
        player.runner.schedule.rest()
        player.runner.schedule.observe(at: clock.now(), seen: false, timeZone: clock.timeZone)
        let due = player.runner.schedule.isDue
        return await showPlaylistItem(player, on: session, direction: .next, stepFirst: due, ticket: session.ticket(userRequest: false),
                                      keepSchedule: !due)
    }

    // MARK: Changes of the displays

    /// One change of the displays is acted on after `displayQuiet` seconds without another.
    func scheduleDisplayChange() {
        pendingDisplayNotes += 1
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performDisplayChange), object: nil)
        perform(#selector(performDisplayChange), with: nil, afterDelay: Self.displayQuiet)
    }

    @objc func performDisplayChange() {
        let notes = pendingDisplayNotes
        pendingDisplayNotes = 0
        let waiters = displayChangeWaiters
        displayChangeWaiters = []
        defer { for waiter in waiters { waiter.resume() } }
        guard !isShuttingDown else { return }
        displayChanges += 1
        log.write("displays: acting on \(notes) notification(s) after \(Self.displayQuiet) s of quiet")
        reconcileScreens(reason: "display reconfiguration")
        scheduleReassert(after: 0.5, reason: "display reconfiguration")
    }

    /// `test-displays` (only with the split hook): the display counts as `count` displays from
    /// the next change, which goes through the same coalescing as a real one; the reply comes
    /// when it has been acted on.
    func testDisplays(_ count: Int) async -> Failure? {
        guard splitHook else {
            return Failure(.badRequest, "unknown request \"test-displays\" (the agent was not started with \(SplitDisplays.variable) and \(Self.hiddenWindowVariable)=1)")
        }
        log.write("TEST HOOK: the display counts as \(count) display(s) from now on")
        splitCount = count
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            displayChangeWaiters.append(continuation)
            scheduleDisplayChange()
        }
        return nil
    }
}
