import AgentCore
import AppKit

// Increment 11, capability `snapshot` (docs/02-architecture.md, "Increment 11 contract", round 1):
// `{"request":"snapshot","action":"take"|"restore"|"drop"}`. One slot holds what the agent would
// save at the moment of `take`: per display the wallpaper or the playlist with its position and
// clocks, and the layout. `restore` applies it the way a start does. The window application takes
// one when its window opens and sends `restore` for «Отмена».

extension AgentController {
    /// The request. All three actions run in the chain of `set` requests, in the order they
    /// were asked: a `set` that is still under way is part of what `take` keeps, `restore` comes
    /// after it, and a `drop` neither overtakes a `take` asked before it (the snapshot would
    /// survive its drop) nor a `restore` asked before it (the restore would find nothing): review
    /// of increment 11, where `drop` cleared the slot at once.
    func snapshot(_ action: SnapshotAction) async -> Failure? {
        switch action {
        case .take:
            return await serialized(tickets: [:]) {
                guard !self.isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
                self.takeSnapshot()
                return nil
            }
        case .drop:
            return await serialized(tickets: [:]) {
                if self.heldSnapshot != nil { self.log.write("snapshot: dropped") }
                self.heldSnapshot = nil
                return nil
            }
        case .restore:
            // Whether a snapshot is held is asked when the request's turn comes: a `take` asked
            // before it may still wait in the chain. Like a restore at start, this is no wish
            // that ends the owner's pause.
            let tickets = Tickets(uniqueKeysWithValues: sessions.values.map { ($0.displayID, $0.ticket(userRequest: false)) })
            return await serialized(tickets: tickets) {
                await self.restoreSnapshot()
            }
        }
    }

    static let noSnapshot = Failure(.noSnapshot, "no snapshot is held (the request snapshot with the action take makes one)")

    /// `state.snapshot`.
    func snapshotState() -> SnapshotState? {
        heldSnapshot.map(SnapshotState.init)
    }

    // MARK: Displays that are about to be shown what is saved for them

    /// A task is about to show this display what is saved for it and has not been through the
    /// chain of `set` requests yet (the restore at the start, a display that appeared). Until it
    /// has, the display counts as showing that (`takeSnapshot`): a snapshot asked for while the
    /// agent is still starting holds the wallpaper, not an empty desktop.
    func expectSavedShow(on session: DisplaySession) {
        awaitedShows[ObjectIdentifier(session), default: 0] += 1
    }

    /// The task has been through the chain (it showed the wallpaper, or could not).
    func savedShowDone(on session: DisplaySession) {
        let key = ObjectIdentifier(session)
        guard let count = awaitedShows[key] else { return }
        awaitedShows[key] = count > 1 ? count - 1 : nil
    }

    // MARK: Take and restore

    /// Keeps the saved state as it is now, with each playlist's position and the time it was
    /// seen so far, and with the displays that show nothing of it.
    func takeSnapshot() {
        let snapshot = makeSnapshot()
        heldSnapshot = snapshot
        let state = SnapshotState(snapshot)
        log.write("snapshot: taken (layout \(state.layout), \(state.entries) saved wallpaper(s) or playlist(s))"
            + (snapshot.notShown.isEmpty ? "" : "; what is saved and does not show now stays away at a restore"))
    }

    /// What the saved state is now, as a snapshot (`takeSnapshot`; round 3: what a loading
    /// application rule puts aside).
    func makeSnapshot() -> WallpaperSnapshot {
        let now = clock.now()
        for (id, player) in playlists {
            guard let session = sessions[id] else { continue }
            // The live playlist goes on counting; the copy in the snapshot stands still
            // (`PersistedState.snapshot`).
            player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
            persisted.recordPlaylistState(player.runner, displayUUID: session.uuid)
        }
        // What the saved state says and what shows differ when the agent was started without a
        // restore, when the restore guard kept the saved wallpaper away, and when it could not
        // be shown. A restore must then not load what was not on screen (review of increment 11).
        var notShown: Set<String> = []
        // The entry for every display: whether a display has it for its own (it has no entry of
        // its own), and whether one of those shows it.
        var forAllUsed = false
        var forAllShown = false
        for session in sessions.values {
            let own = layout != .span && session.uuid.flatMap { persisted.displays[$0] } != nil
            let entry = layout == .span ? persisted.all : persisted.entry(forDisplayUUID: session.uuid)
            guard let entry, entry.path != nil || entry.playlist != nil else { continue }
            let idle = session.current == nil && playlists[session.displayID] == nil && awaitedShows[ObjectIdentifier(session)] == nil
            if !own {
                forAllUsed = true
                if !idle { forAllShown = true }
            }
            if idle { notShown.insert(session.uuid ?? WallpaperSnapshot.everyDisplay) }
        }
        if forAllUsed, !forAllShown { notShown.insert(WallpaperSnapshot.everyDisplay) }
        return persisted.snapshot(takenAt: Date().timeIntervalSince1970, notShown: notShown)
    }

    /// Puts the snapshot back: it becomes the saved state, the layout is the snapshot's, and every
    /// display shows what the saved state says for it, as after a start. A display that already
    /// shows exactly that keeps it (no new load); one the snapshot has nothing for, or that showed
    /// nothing when it was taken, is stopped. The snapshot stays in its slot.
    func restoreSnapshot() async -> Failure? {
        guard !isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
        guard let snapshot = heldSnapshot else { return Self.noSnapshot }
        log.write("snapshot: restoring")
        let failure = await showSnapshot(snapshot, why: "the snapshot was restored")
        if failure == nil { log.write("snapshot: restored") }
        return failure
    }

    /// Makes a snapshot the saved state and shows it the way a start does (the restore of a
    /// snapshot; round 3: a profile, and what a loading application rule put aside). Must run in
    /// the chain of `set` requests.
    func showSnapshot(_ snapshot: WallpaperSnapshot, why: String) async -> Failure? {
        guard !isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
        let old = layout
        let new = snapshot.layout ?? .separate
        persisted.apply(snapshot)
        save()
        // What displays that went away were playing, and what a span was still to show,
        // belonged to the state that is replaced.
        parkedPlaylists.removeAll()
        spanHandOver = nil
        layout = new
        // A screensaver that shows ends first: it shows the wallpapers that are about to change.
        screensaver?.displaysChanged()
        log.write("layout \(old.rawValue) -> \(new.rawValue) (\(why))")
        let failures = await showSavedState(from: old, source: nil, exactPosition: true, why: why,
                                            leftEmpty: { snapshot.leavesEmpty(displayUUID: $0.uuid) })
        // A playlist that was left alone has gone on since the snapshot: its clock, not the
        // snapshot's, is what the saved state holds from here on.
        var recorded = false
        for (id, player) in playlists {
            guard let session = sessions[id] else { continue }
            persisted.recordPlaylistState(player.runner, displayUUID: session.uuid)
            recorded = true
        }
        if recorded { save() }
        return Failure.joined(failures)
    }
}
