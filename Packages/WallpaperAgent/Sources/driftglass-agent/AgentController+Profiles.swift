import AgentCore
import AppKit

// Round 3 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 3, «Profiles»,
// capability `profiles`): `{"request":"profile","action":"save"|"load"|"delete","name":...}`.
// A profile is the layout plus per display a wallpaper or a playlist (`ProfileSpec`, AgentCore).
// `save` describes what shows now, keeps it under the name and returns it in the reply; `load`
// shows one the way a start restores (`showSnapshot`); `delete` forgets the agent's own copy. The
// window application keeps the profiles it lists and writes them into the catalogue file, where
// the tray, the application rules and the hot keys find them by name (the catalogue's first).

extension AgentController {
    /// The profiles that can be loaded by name: the catalogue's, then the agent's own.
    func mergedProfiles() -> [(profile: NamedProfile, origin: String)] {
        ProfileBook.merged(catalogue: catalogueReader.refresh().profiles, own: persisted.profiles ?? [])
    }

    /// `state.profiles`.
    func profileSummaries() -> [ProfileSummary] {
        ProfileBook.summaries(catalogue: catalogueReader.refresh().profiles, own: persisted.profiles ?? [])
    }

    func profileRequest(_ action: ProfileAction, name: String?, profile: ProfileSpec?) async -> Failure? {
        switch action {
        case .save:
            guard let name else { return Failure(.badRequest, "profile save needs \"name\"") }
            // In the chain of `set` requests, so that a `set` under way is part of it.
            return await serialized(tickets: [:]) {
                guard !self.isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
                let captured = self.describeProfile()
                switch ProfileBook.saving(NamedProfile(name: name, profile: captured), into: self.persisted.profiles ?? []) {
                case .success(let list):
                    self.persisted.profiles = list
                    self.save()
                    self.lastSavedProfile = captured
                    self.log.write("profile \"\(LogText.sanitized(name, limit: 80))\": saved (layout \(captured.layout.rawValue), "
                        + "\(captured.shownEntries) wallpaper(s) or playlist(s))")
                    return nil
                case .failure(let failure):
                    return failure
                }
            }
        case .delete:
            guard let name else { return Failure(.badRequest, "profile delete needs \"name\"") }
            return await serialized(tickets: [:]) {
                let before = self.persisted.profiles ?? []
                let after = before.filter { $0.name != name }
                if after.count != before.count {
                    self.persisted.profiles = after.isEmpty ? nil : after
                    self.save()
                    self.log.write("profile \"\(LogText.sanitized(name, limit: 80))\": deleted")
                }
                return nil
            }
        case .load:
            let chosen: ProfileSpec
            let label: String
            if let profile {
                chosen = profile
                label = name.map { "\"\(LogText.sanitized($0, limit: 80))\"" } ?? "of the request"
            } else if let name, let found = ProfileBook.find(name, catalogue: catalogueReader.refresh().profiles, own: persisted.profiles ?? []) {
                chosen = found.profile
                label = "\"\(LogText.sanitized(name, limit: 80))\""
            } else {
                return Failure(.noProfile, "no profile is named \"\(name ?? "")\" (neither in the catalogue file nor among the agent's own)")
            }
            // Like a restore, this is no wish that ends the owner's pause.
            let tickets = Tickets(uniqueKeysWithValues: sessions.values.map { ($0.displayID, $0.ticket(userRequest: false)) })
            return await serialized(tickets: tickets) {
                await self.showProfile(chosen, label: label)
            }
        }
    }

    /// What shows now, as a profile: the layout, and per display its wallpaper (with everything
    /// it was set with), its playlist (at the item that shows) or nothing. In `clone` and `span`
    /// the one wallpaper or playlist of every display; in `separate` also the main display's as
    /// the entry for a display the profile does not name.
    func describeProfile() -> ProfileSpec {
        let now = clock.now()
        for (id, player) in playlists {
            guard let session = sessions[id] else { continue }
            player.runner.schedule.observe(at: now, seen: player.seen, timeZone: clock.timeZone)
            persisted.recordPlaylistState(player.runner, displayUUID: session.uuid)
        }
        var profile = ProfileSpec(layout: layout)
        let sorted = sessions.values.sorted { $0.displayID < $1.displayID }
        switch layout {
        case .clone, .span:
            let source = (mainSession().flatMap { keptEntry(of: $0) == nil ? nil : $0 }) ?? sorted.first { keptEntry(of: $0) != nil }
            profile.all = source.flatMap { keptEntry(of: $0) }.map(ProfileEntry.init(entry:)) ?? ProfileEntry.none
        case .separate:
            for session in sorted {
                guard let uuid = session.uuid else { continue }
                profile.displays[uuid] = keptEntry(of: session).map(ProfileEntry.init(entry:)) ?? ProfileEntry.none
            }
            if let main = mainSession(), let entry = keptEntry(of: main) { profile.all = ProfileEntry(entry: entry) }
        }
        return profile
    }

    /// Shows a profile: it becomes the saved state (the layout, the entry for every display and
    /// the displays' own; what `separate` gets back from `clone` and `span` stays the saved
    /// state's) and every display shows it as after a start. Must run in the chain of `set`
    /// requests.
    func showProfile(_ profile: ProfileSpec, label: String) async -> Failure? {
        guard !isShuttingDown else { return Failure(.busy, "the agent is shutting down") }
        let separate = layout == .separate ? SavedWallpapers(all: persisted.all, displays: persisted.displays) : persisted.separate
        var snapshot = profile.snapshot(at: clock.now(), seed: UInt64.random(in: 0...UInt64.max), timeZone: clock.timeZone, separate: separate)
        // A playlist of the mode `logon` does not step in the session it is loaded in.
        for (uuid, entry) in snapshot.displays where entry.playlist != nil {
            _ = snapshot.displays[uuid]?.playlist?.noteLogin(loginSession)
        }
        _ = snapshot.all?.playlist?.noteLogin(loginSession)
        log.write("profile \(label): loading (layout \(profile.layout.rawValue), \(profile.shownEntries) wallpaper(s) or playlist(s))")
        restoreSkipped = nil
        let failure = await showSnapshot(snapshot, why: "the profile \(label) was loaded")
        if failure == nil { log.write("profile \(label): loaded") }
        return failure
    }
}
