import Foundation

// The sound of a wallpaper that a playlist shows has two hands on it. The window changes it with
// the switch of the settings panel and of a display row: the agent gets `mute`, the library saves
// the choice, and the playlist is handed over again. The agent's own menu-bar item changes it
// too, while the window may not even be open: the agent then writes the choice into the playlist
// item it plays. The library has to follow that, or the next time the application hands the
// playlist over it would put the old value back (the known gap of increment 4, closed by the
// contract "Increment 4, finishing round").
//
// The direction of every change:
//
// - Agent to library. A status that shows a wallpaper of a library playlist (`wallpaper.playlistKey`
//   on a display whose playlist is one of the library) with a `wallpaper.muted` other than what
//   the library holds for that wallpaper: the library takes the agent's value. Nothing is sent to
//   the display that shows it: there the agent has the value.
// - Library to the other displays. The agent keeps a copy of the playlist per display and writes
//   the sound only into the copy of the display that shows the wallpaper. A display that plays a
//   library playlist with that wallpaper and does not show it holds the sound of before, and the
//   library would take that back when the wallpaper comes round there: such a display gets the
//   playlist again, for itself alone and without a message (`noteStaleCopies`).
// - Before every handover the library follows first (`followBeforeHandover`): a handover replaces
//   the agent's copy of every item with what the library holds, so a change made in the agent's
//   menu since the last look must be in the library by then. Statuses are followed in the order
//   they were asked for; one that was asked for before a status already followed is dropped.
// - Window to agent. A choice made in the window wins over every status that was asked for before
//   the choice was in force at the agent: such a status may still show the sound of before, and
//   the library must not take that back. Statuses carry no clock the application could compare,
//   so they are ordered by when they were asked for (`soundClock`): a status counts for a
//   wallpaper only when it was asked for after the last window choice for that wallpaper settled.
// - A window choice that is not in force yet stays open. That is the case while no agent answers
//   (the choice is saved, and the playlist is handed over when an agent answers again), and for
//   the moment in which a playlist moved on to this very wallpaper between the last status and
//   the handover (the agent leaves a showing wallpaper untouched when it gets its playlist
//   again). When the choice settles, a display that shows the wallpaper out of a library playlist
//   with the other sound gets `mute`: that is the window's change arriving late, not an answer to
//   the agent.

/// A sound choice the owner made in the window, until it is known to be in force at the agent.
struct WindowSoundChoice: Equatable, Sendable {
    /// Sound on.
    var on: Bool
    /// The value of `AppModel.soundClock` when the choice was in force at the agent; nil while it
    /// is not (the action is under way, or no agent has answered since).
    var settledAt: Int?
}

/// The plain rules of following the agent for the sound of playlist items.
public enum SoundFollow {
    /// The displays that show the wallpaper with this item key out of a playlist of the library:
    /// the display plays a playlist the library holds (by its name), the wallpaper names the key
    /// as its `playlistKey`, and that playlist holds the key.
    public static func displays(showing key: String, displays: [DisplayInfo], playlists: [PlaylistInfo]) -> [DisplayInfo] {
        displays.filter { display in
            guard let status = display.playlist, let reported = display.wallpaper?.playlistKey else { return false }
            // Round 2: an entry of the display's own playlist (the strip) names its wallpaper in its key.
            if let entry = PlaylistKey.parts(reported) { return entry.item == key }
            return reported == key && playlists.contains { $0.isNamed(status.name) && $0.contains(key) }
        }
    }

    /// What a status says about the sound of the playlist items that show: item key to `muted`.
    /// Only wallpapers of library playlists count (see `displays(showing:)`), and only when the
    /// agent says whether they are muted. Two displays that show the same wallpaper with
    /// different sound say nothing about it: neither is taken.
    public static func reports(displays: [DisplayInfo], playlists: [PlaylistInfo]) -> [String: Bool] {
        var found: [String: Set<Bool>] = [:]
        for display in displays {
            guard let status = display.playlist, let wallpaper = display.wallpaper, let key = wallpaper.playlistKey, let muted = wallpaper.muted else { continue }
            // Round 2: an entry of the display's own playlist (the strip) counts for its wallpaper.
            if let entry = PlaylistKey.parts(key) {
                found[entry.item, default: []].insert(muted)
                continue
            }
            guard playlists.contains(where: { $0.isNamed(status.name) && $0.contains(key) }) else { continue }
            found[key, default: []].insert(muted)
        }
        return found.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    /// Whether a status that was asked for at `mark` (the value of the sound clock then) may
    /// decide the sound of a wallpaper in the library. It may when the window made no choice for
    /// that wallpaper, or when the last one was in force at the agent before the status was asked
    /// for. A choice that is still open, or that settled later, wins over the status.
    static func mayFollow(_ choice: WindowSoundChoice?, sentAt mark: Int) -> Bool {
        guard let choice else { return true }
        guard let settled = choice.settledAt else { return false }
        return settled <= mark
    }

    /// Whether the library has to change for a report: it holds `soundOn` (nil until the owner
    /// chose, which means the default: `defaultOn`) and the agent reports `muted`.
    public static func differs(savedSoundOn: Bool?, agentMuted: Bool, defaultOn: Bool) -> Bool {
        (savedSoundOn ?? defaultOn) == agentMuted
    }
}

extension AppModel.Action {
    /// The actions with which the window changes the sound of a wallpaper.
    var changesSound: Bool {
        switch self {
        case .sound, .setItemSound: return true
        default: return false
        }
    }
}

extension AppModel {
    /// The regular look at the agent while the window is open (every two seconds): its state,
    /// the sound of playlist items the owner changed from the agent's menu, and whatever is due
    /// (a playlist for a display whose copy holds the sound of before, a playlist that changed
    /// while no agent answered, a sound choice of the window that is not in force yet). Silent
    /// unless one of those has something to say.
    public func poll(includeJob: Bool) async {
        // Increment 8: nothing is handed over or written while the application removes its folder.
        guard !frozenForRemoval else { return }
        let serial = message?.serial
        await look(includeJob: includeJob)
        await flushPlaylistResends(since: serial)
        await flushStripResends()
        await settleWindowSound()
    }

    /// Asks the agent for its state and lets the library follow what that status says about the
    /// sound of playlist items.
    func look(includeJob: Bool) async {
        // Read before the request goes out: the status is then known to be newer than every
        // window choice that had settled by now, and not known to be newer than any other.
        let mark = soundClock
        lookCount += 1
        let serial = lookCount
        guard let state = await refresh(includeJob: includeJob) else { return }
        await followAgentSound(state, sentAt: mark, look: serial)
    }

    /// The look that goes before every handover of a playlist. A handover replaces the agent's
    /// copy of each item with what the library holds, while the wallpaper that shows is left as
    /// it is: a sound the owner chose in the agent's menu since the last look would stay on the
    /// display, be overwritten in the copy, and come up as the old sound one round later (and the
    /// library would then take that back). So the library follows first, and the playlist is
    /// resolved from the library afterwards. An agent that does not answer changes nothing here:
    /// the handover itself finds that out and says so.
    func followBeforeHandover() async {
        let mark = soundClock
        lookCount += 1
        let serial = lookCount
        guard case .success(let reply) = await send(.status, timeout: 3), let state = reply.state else { return }
        agent = .running(state)
        await followAgentSound(state, sentAt: mark, look: serial)
    }

    /// The window made a sound choice for this wallpaper and saved it. Until it has settled no
    /// status decides the sound of this wallpaper.
    func noteWindowSound(key: String, on: Bool) {
        windowSound[key] = WindowSoundChoice(on: on, settledAt: nil)
        followedSound[key] = nil
    }

    /// The library takes the agent's value for every playlist item whose sound this status shows
    /// and that the library holds otherwise. `mark` is the sound clock of the moment the status
    /// was asked for, `serial` the count of the look that asked for it. Nothing is sent to the
    /// display a value is taken from, and no playlist is marked for a handover to every display;
    /// a display that plays the wallpaper's playlist without showing the wallpaper is due for
    /// the playlist (`noteStaleCopies`).
    func followAgentSound(_ state: AgentSnapshot, sentAt mark: Int, look serial: Int) async {
        // One status after the other.
        while soundFollowRunning {
            await withCheckedContinuation { soundFollowWaiters.append($0) }
        }
        // While the window carries a sound change out nothing is decided, and a status that was
        // asked for before one already followed is too old to decide anything: the next look is
        // two seconds away.
        guard libraryLoaded, soundChoicesInTheMaking == 0, serial > followedLook else { return }
        followedLook = serial
        var due: [String: Bool] = [:]
        for (key, muted) in SoundFollow.reports(displays: state.displays, playlists: playlists) where followedSound[key] != muted {
            if SoundFollow.mayFollow(windowSound[key], sentAt: mark) { due[key] = muted }
        }
        guard !due.isEmpty else { return }
        soundFollowRunning = true
        defer {
            soundFollowRunning = false
            let waiting = soundFollowWaiters
            soundFollowWaiters = []
            for waiter in waiting { waiter.resume() }
        }
        let wanted = due
        let library = self.library
        let defaultOn = soundDefault.on
        // Queued before this function is suspended: a window action that starts after the checks
        // above saves its choice behind this work, never in front of it.
        let result: Result<[String], LibraryFailure> = await withCheckedContinuation { continuation in
            library.enqueue({ service -> [String] in
                var taken: [String] = []
                for (key, muted) in wanted.sorted(by: { $0.key < $1.key }) {
                    guard SoundFollow.differs(savedSoundOn: try service.savedSettings(key: key).soundOn, agentMuted: muted, defaultOn: defaultOn) else { continue }
                    try service.changeSettings(key: key) { $0.soundOn = !muted }
                    taken.append(key)
                }
                return taken
            }, completion: { continuation.resume(returning: $0) })
        }
        // Compared once per value: the library is asked again when the agent reports another
        // value, or after the window changed the sound itself.
        for (key, muted) in wanted where windowSound[key]?.settledAt != nil || windowSound[key] == nil { followedSound[key] = muted }
        switch result {
        case .success(let taken):
            guard !taken.isEmpty else { return }
            soundFollowed += taken.count
            noteStaleCopies(of: taken, in: state)
            if let shown = settingsItemID, taken.contains(shown) { await loadSettingsSubject(shown) }
            changed()
        case .failure(let failure):
            fail(Text.soundFollowFailed(wanted.keys.sorted().map { title(forKey: $0) ?? $0 }, Text.failure(failure)))
        }
    }

    /// The library took the sound of these wallpapers from the displays that show them. The
    /// agent keeps a copy of the playlist per display, and a change of the sound is written only
    /// into the copy of the display that shows the wallpaper. Every other display that plays a
    /// playlist of the library holding one of the wallpapers has the sound of before in its copy:
    /// when it comes to that wallpaper it would show it with the old sound, and the library would
    /// take that back. Such a display is due for the playlist as the library holds it now.
    /// Nothing is marked for a display that shows the wallpaper itself.
    func noteStaleCopies(of keys: [String], in state: AgentSnapshot) {
        for display in state.displays {
            if display.playsStrip {
                // Round 2: the display's own playlist; due when it holds one of the wallpapers
                // without showing it.
                let shown = display.wallpaper?.playlistKey.map(PlaylistKey.item(of:))
                let held = stripKeys[AppModel.monitorKey(display)] ?? []
                if keys.contains(where: { key in key != shown && held.contains { $0.hasPrefix(key + "\t") } }) {
                    stripsToResend.insert(AppModel.monitorKey(display))
                }
                continue
            }
            guard let status = display.playlist, let known = playlist(named: status.name) else { continue }
            let shown = display.wallpaper?.playlistKey
            if keys.contains(where: { $0 != shown && known.contains($0) }) { soundHandovers[display.id, default: []].insert(known.name) }
        }
    }

    /// Settles the sound choices of the window that are still open, once the action that made
    /// them has ended and an agent answers: a display that shows the wallpaper out of a library
    /// playlist with the other sound gets `mute` (the playlist moved on to it before the agent got
    /// the playlist again, or the choice was made while no agent answered). From then on the
    /// agent is followed again for that wallpaper, by statuses asked for after this moment.
    func settleWindowSound() async {
        guard soundActionsInFlight == 0, windowSound.contains(where: { $0.value.settledAt == nil }), let state = snapshot else { return }
        // A playlist that is still due (no agent took it) carries the choice: not settled yet.
        guard playlistsToResend.isEmpty else { return }
        for key in windowSound.filter({ $0.value.settledAt == nil }).keys.sorted() {
            guard let choice = windowSound[key], choice.settledAt == nil else { continue }
            if state.can("mute") {
                for display in SoundFollow.displays(showing: key, displays: displays, playlists: playlists) where display.wallpaper?.muted == choice.on {
                    let change = AgentRequest.mute(display: display.id, muted: !choice.on)
                    let result = await send(change, timeout: change.defaultTimeout)
                    if case .success(let reply) = result, let newState = reply.state {
                        agent = .running(newState)
                        changed()
                    }
                }
            }
            // A newer choice for the same wallpaper settles by itself.
            guard windowSound[key] == choice else { continue }
            soundClock += 1
            windowSound[key]?.settledAt = soundClock
            followedSound[key] = nil
        }
    }
}
