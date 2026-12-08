import Foundation
import LibraryKit

// Increment 11, round 3: the window's door to what LibraryKit's schema 9 keeps and does for the
// updates, «Сверить подписки со Steam», the profiles and the hot keys (LibraryKit README, "Schema
// 9 and round 3"). Nothing here downloads: the Steam client keeps his items up to date itself.

extension LibraryService {
    /// A session over the client's Workshop with this library's import rules, for «Обновить» and
    /// «Сверить подписки со Steam».
    func clientSession() throws -> ClientWorkshopSession {
        ClientWorkshopSession(store: try store(), client: clientWorkshop(), importOptions: importOptions)
    }

    /// «Проверить обновления» and the daily check: one look at the client, then the keyless
    /// details of every present Workshop item the client does not hold (100 ids a request).
    public func checkUpdates() async throws -> UpdateCheckReport {
        let store = try store()
        return try await store.checkUpdates(client: clientWorkshop(), catalog: catalog)
    }

    /// «Обновлять автоматически», the moment of the last check that reached the Workshop, and
    /// whether the daily check is due.
    public func updateSettings(now: Date) throws -> (automatic: Bool, checkedAt: Int64?, due: Bool) {
        let store = try store()
        return (try store.automaticUpdates(), try store.lastUpdateCheck(), try store.updateCheckDue(now: now))
    }

    public func setAutomaticUpdates(_ on: Bool) throws { try store().setAutomaticUpdates(on) }

    /// «Обновить» of one wallpaper: the client's newer copy is imported now (beside the old one and
    /// swapped in, its settings kept). Returns whether a newer copy was taken.
    public func applyClientUpdate(workshopID: String) throws -> Bool {
        var session = try clientSession()
        let pass = try session.applyUpdate(workshopID: workshopID)
        return pass.events.contains { $0.kind == .replaced || $0.kind == .imported }
    }

    /// «Сверить подписки со Steam»: the client's list brought into `subscriptions`, the new ids
    /// waiting for its download, those that left marked with the copy kept.
    public func checkSubscriptions() throws -> SubscriptionCheckReport {
        var session = try clientSession()
        return try session.checkSubscriptions()
    }

    /// The playlist a profile keeps for a display, as the agent can play it (the entries whose
    /// wallpaper has files and can be shown on a Mac, each with its preset), like `resolveStrip`.
    public func resolveProfilePlaylist(_ playlist: WallpaperProfile.Playlist, display: String, limit: Int) throws -> ResolvedStrip {
        let options = LibraryService.playlistOptions(playlist.settings)
        var resolved = ResolvedStrip(display: display, name: playlist.name, options: options, items: [])
        var subjects: [String: SettingsSubject?] = [:]
        for (index, entry) in playlist.entries.enumerated() {
            if resolved.items.count >= max(0, limit) {
                resolved.overLimit += 1
                continue
            }
            if subjects[entry.itemKey] == nil { subjects[entry.itemKey] = .some(try settingsSubject(key: entry.itemKey)) }
            guard var subject = subjects[entry.itemKey] ?? nil, subject.folderPath != nil else {
                resolved.notDownloaded += 1
                continue
            }
            if Text.kindNotPlayable(subject.kind, title: subject.title) != nil {
                resolved.notPlayable += 1
                continue
            }
            if let name = entry.presetName, let preset = subject.presets.first(where: { $0.name.lowercased() == name.lowercased() }) {
                subject.saved.properties = preset.properties
                subject.saved.options = preset.options
            }
            // An entry number of its own inside the profile, so that a wallpaper may repeat.
            resolved.items.append(ResolvedStrip.Item(entryID: Int64(index + 1), subject: subject, dayEnd: entry.dayEnd))
        }
        return resolved
    }

    /// What the profiles name, for the catalogue's stamp: they are resolved again only when it changed.
    public func profilesStamp() throws -> String {
        let store = try store()
        let profiles = try store.profiles()
        var lines = profiles.map { "profile \($0.name) \($0.updatedAt) \(String(describing: $0.displays))" }
        var described = Set<String>()
        for profile in profiles {
            for display in profile.displays {
                for key in ([display.wallpaper].compactMap { $0 } + (display.playlist?.entries.map(\.itemKey) ?? [])) where described.insert(key).inserted {
                    if let item = try store.item(key: key) {
                        lines.append("item \(item.key) \(item.updatedAt) \(item.filesPresent) \(item.relativePath ?? "-")")
                        lines.append("settings \(String(describing: try store.settings(key: item.key)))")
                    }
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}
