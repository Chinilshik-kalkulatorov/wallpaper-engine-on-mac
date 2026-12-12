import Foundation
import LibraryKit

// Increment 11, round 3: application rules (capability `app-rules`), hot keys (capability
// `hotkeys`, only in an agent whose probe 4a passed) and profiles (capability `profiles`, and
// without it the window's own requests). The library keeps them in its own terms (an item key, a
// saved playlist's or a profile's name, a display key: LibraryKit's `AppRule`, `Hotkey`,
// `WallpaperProfile`); the agent takes what it can show (a `set` payload, a playlist's name in the
// catalogue or the playlist itself, a profile's name or the profile itself, a display id). This
// file translates, and hands the lists to the agent whenever they or the agent change. A control
// exists only when the agent lists its capability.

extension AppModel {
    func executeAutomation(_ action: Action) async {
        switch action {
        case .loadAutomation:
            await readAutomation()
            await syncAutomation(force: true)
        case .addAppRule(let rule):
            await changeRules(Text.appRuleAdded(rule.name)) { try $0.store().addAppRule(rule) }
        case .replaceAppRule(let index, let rule):
            await changeRules(Text.appRuleChanged(rule.name)) { try $0.store().replaceAppRule(at: index, with: rule) }
        case .removeAppRule(let index):
            let name = automation.appRules.indices.contains(index) ? automation.appRules[index].name : ""
            await changeRules(Text.appRuleRemoved(name)) { try $0.store().removeAppRule(at: index) }
        case .moveAppRule(let from, let to):
            await changeRules(Text.appRuleMoved) { try $0.store().moveAppRule(from: from, to: to) }
        case .setHotkey(let hotkey):
            await setHotkey(hotkey)
        case .removeHotkey(let actionName, let value, let location):
            guard let kind = Hotkey.Action(rawValue: actionName) else { return }
            switch await library.run({ try $0.store().removeHotkey(action: kind, value: value, location: location) }) {
            case .failure(let failure): fail(Text.hotkeyNotSaved(Text.failure(failure)))
            case .success:
                await readAutomation()
                await syncHotkeys(force: false)
                say(Text.hotkeyRemoved(kind.title))
            }
        case .saveProfile(let name):
            await saveProfile(name: name)
        case .loadProfile(let name):
            await loadProfile(name: name)
        case .deleteProfile(let name):
            switch await library.run({ try $0.store().deleteProfile(name: name) }) {
            case .failure(let failure): fail(Text.profileNotSaved(Text.failure(failure)))
            case .success:
                // A profile of that name the agent keeps itself goes too.
                if let state = snapshot, state.can(RoundThreeCapability.profiles), state.profiles?.contains(where: { $0.name == name && $0.origin == "agent" }) == true,
                   let request = try? AgentRequest.profile(action: "delete", name: name, profile: nil) {
                    _ = await self.request(request)
                }
                await readAutomation()
                await syncAutomation(force: false)
                scheduleCatalogue()
                say(Text.profileDeleted(name))
            }
        case .renameProfile(let old, let new):
            switch await library.run({ try $0.store().renameProfile(from: old, to: new) }) {
            case .failure(let failure): fail(Text.profileNotSaved(Text.failure(failure)))
            case .success:
                await readAutomation()
                await syncAutomation(force: false)
                scheduleCatalogue()
                say(Text.profileRenamed(old, new))
            }
        default:
            break
        }
    }

    // MARK: - Reading and handing over

    /// Reads the rules, the hot keys and the profiles of the library.
    func readAutomation() async {
        let result = await library.run { service -> (AutomationState, [String]) in
            let store = try service.store()
            var state = AutomationState()
            state.appRules = try store.appRules()
            state.hotkeys = try store.hotkeys()
            state.profiles = try store.profiles()
            state.loaded = true
            return (state, try service.savedPlaylistNames())
        }
        guard case .success(let read) = result else { return }
        let state = read.0
        if read.1 != savedPlaylistNames {
            savedPlaylistNames = read.1
            changed()
        }
        if state != automation {
            automation = state
            changed()
        }
    }

    /// Hands the rules and the hot keys to an agent that takes them, when they differ from what it
    /// was given last (`force`: also when they do not; a new start of the agent, «Загрузить»).
    func syncAutomation(force: Bool) async {
        await syncAppRules(force: force)
        await syncHotkeys(force: force)
    }

    /// After a status: a new start of the agent (another pid) gets the lists again.
    func syncAutomationAfterStatus() async {
        guard let state = snapshot, let pid = state.pid else { return }
        guard state.can(RoundThreeCapability.appRules) || state.can(RoundThreeCapability.hotkeys) else { return }
        guard automationSentTo != pid else { return }
        automationSentTo = pid
        if !automation.loaded { await readAutomation() }
        // Nothing is sent while neither side holds any: an empty list says nothing new.
        if !automation.appRules.isEmpty || (state.appRuleCount ?? 0) > 0 { await syncAppRules(force: true) }
        if !automation.hotkeys.isEmpty || !(state.hotkeys ?? []).isEmpty { await syncHotkeys(force: true) }
    }

    /// `reportSkipped`: a change of the rules says which were left out even when what the agent
    /// gets did not change (a new rule whose target cannot be shown).
    private func syncAppRules(force: Bool, reportSkipped: Bool = false) async {
        guard let state = snapshot, state.can(RoundThreeCapability.appRules) else { return }
        let made = await agentRules(automation.appRules, state: state)
        guard let request = try? AgentRequest.setAppRules(made.rules) else { return }
        guard force || request.line != appRulesSent else {
            if reportSkipped, !made.skipped.isEmpty { fail(Text.appRulesSkipped(made.skipped)) }
            return
        }
        let result = await self.request(request)
        if case .success(let reply) = result {
            if let state = reply.state { agent = .running(state) }
            if reply.ok {
                appRulesSent = request.line
                if !made.skipped.isEmpty { fail(Text.appRulesSkipped(made.skipped)) }
            } else {
                appRulesSent = nil
                fail(Text.appRulesRefused(DisplayText.clean(reply.error ?? "", limit: 300)))
            }
        }
    }

    private func syncHotkeys(force: Bool) async {
        guard let state = snapshot, state.can(RoundThreeCapability.hotkeys) else { return }
        let made = await agentHotkeys(automation.hotkeys, state: state)
        guard let request = try? AgentRequest.setHotkeys(made) else { return }
        guard force || request.line != hotkeysSent else { return }
        let result = await self.request(request)
        if case .success(let reply) = result {
            if let state = reply.state { agent = .running(state) }
            if reply.ok {
                hotkeysSent = request.line
            } else {
                hotkeysSent = nil
                fail(Text.hotkeysRefused(DisplayText.clean(reply.error ?? "", limit: 300)))
            }
        }
    }

    private func changeRules(_ done: String, _ work: @escaping @Sendable (LibraryService) throws -> [AppRule]) async {
        switch await library.run(work) {
        case .failure(let failure):
            fail(Text.appRuleNotSaved(Text.appRuleRefusal(failure)))
        case .success:
            await readAutomation()
            say(done)
            await syncAppRules(force: false, reportSkipped: true)
        }
    }

    private func setHotkey(_ hotkey: Hotkey) async {
        switch await library.run({ try $0.store().setHotkey(hotkey) }) {
        case .failure(let failure):
            fail(Text.hotkeyNotSaved(Text.hotkeyRefusal(failure)))
        case .success(let change):
            await readAutomation()
            say(Text.hotkeySet(HotkeyText.keys(hotkey), title: hotkey.title ?? hotkey.action.title, displaced: change.displaced.map { $0.title ?? $0.action.title }))
            await syncHotkeys(force: false)
        }
    }

    // MARK: - Translating for the agent

    /// What `set` takes for a wallpaper of the library, with what is saved for it.
    func wallpaperPayload(key: String, state: AgentSnapshot) async -> [String: Any]? {
        guard case .success(let found?) = await library.run({ try $0.settingsSubject(key: key) }), let folder = found.folderPath,
              Text.kindNotPlayable(found.kind, title: found.title) == nil else { return nil }
        return wallpaperPayload(found, folder: folder, state: state)
    }

    func wallpaperPayload(_ subject: SettingsSubject, folder: String, state: AgentSnapshot) -> [String: Any] {
        let plan = ApplyPlan(subject: subject, kind: subject.kind, sound: soundDefault)
        var payload: [String: Any] = ["path": folder, "muted": plan.muted]
        if !plan.properties.isEmpty { payload["properties"] = plan.properties.mapValues(\.jsonObject) }
        if plan.allowNetwork { payload["allowNetwork"] = true }
        let options = plan.optionValues(for: state)
        if !options.isEmpty { payload["options"] = options.mapValues(\.jsonObject) }
        if let engine = plan.engineName(for: state), !engine.isEmpty { payload["engine"] = engine }
        return payload
    }

    /// A saved playlist as the agent loads it: its name, when the agent reads the catalogue (where
    /// the window lists it), else the playlist itself.
    func playlistTarget(name: String, state: AgentSnapshot) async -> Any? {
        if state.can("catalogue"), savedPlaylistNames.contains(where: { $0.lowercased() == name.lowercased() }) || playlists.contains(where: { $0.isNamed(name) }) {
            return name
        }
        guard case .success(let resolved) = await library.run({ try $0.resolvePlaylist(name) }) else { return nil }
        let request = playlistRequest(resolved)
        return request.items.isEmpty ? nil : request.jsonObject
    }

    /// A profile as the agent loads it: its name, when the agent lists it (the catalogue's
    /// `profiles`), else the profile itself. Nil for a profile with a wallpaper or a playlist that
    /// cannot be shown now: the agent would leave that display empty (it keeps no display "as it
    /// is"), so the rule or the key is left out and named until the profile is saved again.
    func profileTarget(name: String, state: AgentSnapshot) async -> Any? {
        if state.profiles?.contains(where: { $0.name == name }) == true { return name }
        guard let profile = automation.profiles.first(where: { $0.name.lowercased() == name.lowercased() }) else { return nil }
        let made = await agentProfile(profile, state: state)
        return made.complete ? made.profile : nil
    }

    /// The library's rules as `set-app-rules` takes them; a rule whose target cannot be shown is
    /// left out and named.
    func agentRules(_ rules: [AppRule], state: AgentSnapshot) async -> (rules: [[String: Any]], skipped: [String]) {
        var made: [[String: Any]] = []
        var skipped: [String] = []
        for rule in rules {
            var object: [String: Any] = ["app": rule.app, "name": rule.name, "condition": rule.condition.rawValue, "action": rule.action.rawValue]
            if let target = rule.target, rule.action.needsTarget {
                let resolved: Any?
                switch rule.action {
                case .loadwallpaper: resolved = await wallpaperPayload(key: target, state: state)
                case .loadplaylist: resolved = await playlistTarget(name: target, state: state)
                default: resolved = await profileTarget(name: target, state: state)
                }
                guard let resolved else {
                    skipped.append(rule.name)
                    continue
                }
                object["target"] = resolved
            }
            made.append(object)
        }
        return (made, skipped)
    }

    /// The library's hot keys as `set-hotkeys` takes them; a key whose target is gone is left out.
    func agentHotkeys(_ keys: [Hotkey], state: AgentSnapshot) async -> [[String: Any]] {
        var made: [[String: Any]] = []
        for key in keys {
            var object: [String: Any] = ["action": key.action.rawValue, "keyCode": key.keyCode, "modifiers": key.modifiers.sorted().map(\.rawValue)]
            if let value = key.value, key.action.needsValue {
                let resolved: Any?
                switch key.action {
                case .wallpaper: resolved = await wallpaperPayload(key: value, state: state)
                case .playlist: resolved = await playlistTarget(name: value, state: state)
                default: resolved = await profileTarget(name: value, state: state)
                }
                guard let resolved else { continue }
                object["value"] = resolved
            }
            if let location = key.location, key.action == .wallpaper || key.action == .playlist,
               let display = state.displays.first(where: { AppModel.monitorKey($0).lowercased() == location.lowercased() }) {
                object["display"] = Int(display.id)
            }
            if let title = key.title { object["title"] = String(title.prefix(200)) }
            made.append(object)
        }
        return made
    }

    /// A profile of the library as the agent shows it (`profile load`, the catalogue's `profiles`).
    struct AgentProfile {
        /// The layout and per display (by UUID) a wallpaper, a playlist or nothing.
        var profile: [String: Any]
        /// Item keys and playlist names that cannot be shown now (gone, not downloaded, empty).
        var missing: [String]
        /// Every entry could be translated. The agent replaces its whole saved state with a
        /// profile, and a display the profile names no entry for is left empty, so a profile that
        /// is not complete is never handed to it: the window loads it display by display and
        /// leaves such a display as it is.
        var complete: Bool
        /// Entries for displays that are not connected now (sent by UUID: the agent keeps them).
        var notConnected: Int
    }

    /// `none` only for an entry that names neither a wallpaper nor a playlist; an entry whose
    /// wallpaper or playlist cannot be shown is left out, named in `missing`, and makes the
    /// profile incomplete.
    func agentProfile(_ profile: WallpaperProfile, state: AgentSnapshot) async -> AgentProfile {
        var displays: [String: Any] = [:]
        var all: [String: Any]?
        var missing: [String] = []
        var complete = true
        var notConnected = 0
        let limit = state.can("playlist-modes") ? PlaylistOptions.maximumItemsRoundTwo : PlaylistOptions.maximumItems
        for entry in profile.displays {
            var made: [String: Any]?
            if let key = entry.wallpaper {
                if let payload = await profileWallpaperPayload(key: key, presetName: entry.presetName, state: state) {
                    made = ["wallpaper": payload]
                } else if !missing.contains(key) {
                    missing.append(key)
                }
            } else if let playlist = entry.playlist {
                switch await library.run({ try $0.resolveProfilePlaylist(playlist, display: entry.display, limit: limit) }) {
                case .success(let resolved):
                    let request = stripRequest(resolved, start: nil)
                    if request.items.isEmpty { missing.append(playlist.name) } else { made = ["playlist": request.jsonObject] }
                case .failure:
                    missing.append(playlist.name)
                }
            } else {
                made = ["none": true]
            }
            guard let made else {
                complete = false
                continue
            }
            if entry.display == WallpaperProfile.Display.allDisplays {
                all = made
            } else if let target = agentUUID(forDisplayKey: entry.display, state: state) {
                displays[target.uuid] = made
                if !target.attached { notConnected += 1 }
            } else {
                // A display named by an id the agent does not report: no UUID to keep it under.
                notConnected += 1
            }
        }
        var object: [String: Any] = ["layout": profile.layout.rawValue, "displays": displays]
        if let all { object["all"] = all }
        return AgentProfile(profile: object, missing: missing, complete: complete, notConnected: notConnected)
    }

    /// A wallpaper of a profile with the preset it was saved with.
    func profileWallpaperPayload(key: String, presetName: String?, state: AgentSnapshot) async -> [String: Any]? {
        guard case .success(let found?) = await library.run({ try $0.settingsSubject(key: key) }), let folder = found.folderPath,
              Text.kindNotPlayable(found.kind, title: found.title) == nil else { return nil }
        var subject = found
        if let presetName, let preset = subject.presets.first(where: { $0.name.lowercased() == presetName.lowercased() }) {
            subject.saved.properties = preset.properties
            subject.saved.options = preset.options
        }
        return wallpaperPayload(subject, folder: folder, state: state)
    }

    /// The UUID for a display key of the library (a UUID, or `id:<n>`), and whether the agent
    /// reports that display now. A UUID that is not connected is kept as it is (the agent keeps
    /// an entry for it); an id the agent does not report has no UUID: nil.
    func agentUUID(forDisplayKey key: String, state: AgentSnapshot) -> (uuid: String, attached: Bool)? {
        if key.hasPrefix("id:"), let id = UInt32(key.dropFirst(3)) {
            return state.displays.first { $0.id == id }?.uuid.map { ($0, true) }
        }
        if let found = state.displays.first(where: { ($0.uuid ?? "").lowercased() == key.lowercased() })?.uuid { return (found, true) }
        return key.isEmpty ? nil : (key, false)
    }

    // MARK: - Profiles

    /// «Сохранить профиль»: the layout and what every display shows now (a wallpaper, or the
    /// display's playlist).
    private func saveProfile(name: String) async {
        guard let state = snapshot else {
            fail(Text.agentNotRunningError)
            return
        }
        let layout = WallpaperProfile.Layout(rawValue: state.layout ?? "separate") ?? .separate
        var wanted: [(key: String, display: DisplayInfo)] = []
        if layout == .separate {
            wanted = state.displays.map { (AppModel.monitorKey($0), $0) }
        } else if let main = state.displays.first(where: { $0.isMain == true }) ?? state.displays.first {
            wanted = [(WallpaperProfile.Display.allDisplays, main)]
        }
        let entries = wanted.map { (key: $0.key, monitor: AppModel.monitorKey($0.display), playsStrip: $0.display.playlist != nil,
                                    source: $0.display.wallpaper?.source) }
        let result = await library.run { service -> (profile: WallpaperProfile, replaced: Bool) in
            let store = try service.store()
            var displays: [WallpaperProfile.Display] = []
            for entry in entries {
                if entry.playsStrip, var display = try store.profileDisplay(fromDisplayPlaylist: entry.monitor) {
                    display.display = entry.key
                    displays.append(display)
                } else if let source = entry.source, let key = try service.key(forFolder: source) {
                    displays.append(WallpaperProfile.Display(display: entry.key, wallpaper: key))
                }
            }
            guard !displays.isEmpty else { throw LibraryFailure.other(Text.profileNothingShows) }
            return try store.saveProfile(name: name, layout: layout, displays: displays)
        }
        switch result {
        case .failure(let failure):
            fail(Text.profileNotSaved(Text.profileRefusal(failure)))
        case .success(let saved):
            await readAutomation()
            scheduleCatalogue()
            await syncAutomation(force: false)
            say(Text.profileSaved(saved.profile.name, replaced: saved.replaced, displays: saved.profile.displays.count))
        }
    }

    /// «Загрузить профиль»: the layout, then per display its wallpaper or playlist. With the
    /// agent's `profiles` a complete profile goes in one request (the agent shows it the way a
    /// start restores); without it, or when a wallpaper or a playlist of the profile cannot be
    /// shown now, the window sends `set-layout` and per display `set` or `set-playlist`, and a
    /// display whose part cannot be shown is left as it is and named.
    func loadProfile(name: String) async {
        guard let state = snapshot else {
            fail(Text.agentNotRunningError)
            return
        }
        let loaded = await library.run { try $0.store().loadProfile(name: name) }
        guard case .success(let load) = loaded else {
            if case .failure(let failure) = loaded { fail(Text.profileNotLoaded(name, Text.profileRefusal(failure))) }
            return
        }
        let made = await agentProfile(load.profile, state: state)
        var seen = Set<String>()
        let missing = (load.missingKeys + made.missing).filter { seen.insert($0).inserted }.map { title(forKey: $0) ?? $0 }
        var ok = true
        var refusal: String?
        var kept = 0
        if state.can(RoundThreeCapability.profiles), made.complete {
            guard let request = try? AgentRequest.profile(action: "load", name: nil, profile: made.profile) else {
                fail(Text.requestNotEncodable("profile"))
                return
            }
            let result = await self.request(request)
            switch result {
            case .success(let reply):
                if let state = reply.state { agent = .running(state) }
                ok = reply.ok
                if !reply.ok { refusal = refusalText(reply, appending: nil) }
            case .failure(let error):
                ok = false
                refusal = error.description
            }
        } else {
            // The window's own requests: the layout first, then every display it can show.
            if state.can("layout"), (state.layout ?? "separate") != load.profile.layout.rawValue,
               let layoutRequest = try? AgentRequest.setLayout(DisplayLayout(rawValue: load.profile.layout.rawValue) ?? .separate) {
                if case .success(let reply) = await self.request(layoutRequest), !reply.ok { refusal = refusalText(reply, appending: nil) }
            }
            let limit = stripItemLimit
            for entry in load.profile.displays {
                var display: UInt32?
                if entry.display != WallpaperProfile.Display.allDisplays {
                    guard let found = state.displays.first(where: { AppModel.monitorKey($0).lowercased() == entry.display.lowercased()
                        || ($0.uuid ?? "").lowercased() == entry.display.lowercased() }) else { continue }
                    display = state.displays.count > 1 ? found.id : nil
                }
                var request: AgentRequest?
                if let key = entry.wallpaper {
                    if var payload = await profileWallpaperPayload(key: key, presetName: entry.presetName, state: state) {
                        if let display { payload["display"] = Int(display) }
                        request = try? AgentRequest(name: "set", fields: payload)
                    }
                } else if let playlist = entry.playlist,
                          case .success(let resolved) = await library.run({ try $0.resolveProfilePlaylist(playlist, display: entry.display, limit: limit) }) {
                    let strip = stripRequest(resolved, start: nil)
                    if !strip.items.isEmpty { request = try? AgentRequest.setPlaylist(strip, display: display) }
                } else if entry.wallpaper == nil, entry.playlist == nil {
                    // An entry that names nothing: the display shows nothing.
                    request = AgentRequest.stop(display: display)
                }
                guard let request else {
                    kept += 1
                    continue
                }
                switch await self.request(request) {
                case .success(let reply):
                    if let state = reply.state { agent = .running(state) }
                    if !reply.ok {
                        ok = false
                        refusal = refusalText(reply, appending: nil)
                    }
                case .failure(let error):
                    ok = false
                    refusal = error.description
                }
            }
        }
        await reloadLibrary(report: false)
        await refresh(includeJob: false)
        if ok {
            let text = Text.profileLoaded(load.profile.name, missing: missing, kept: kept, notConnected: made.notConnected)
            if missing.isEmpty { say(text) } else { fail(text) }
        } else {
            fail(Text.profileNotLoaded(load.profile.name, refusal ?? Text.agentNotRunningError))
        }
    }

    // MARK: - What the window draws

    /// The editor «Правила для приложений».
    public var appRulesView: AppRulesView {
        let state = snapshot
        let offered = state?.can(RoundThreeCapability.appRules) == true
        let reason: String? = state == nil ? Text.appRulesNeedAgent : (offered ? nil : Text.appRulesNotInAgent)
        let active = state?.activeAppRule
        let rows = automation.appRules.enumerated().map { index, rule in
            AppRuleRow(index: index, rule: rule, appText: rule.name.isEmpty ? rule.app : rule.name, conditionText: rule.condition.title,
                       actionText: rule.action.title, targetText: rule.target.map { targetTitle(action: rule.action, target: $0) },
                       active: active?.index == index && active?.app == rule.app)
        }
        let running = (runningApplications?() ?? []).filter { $0.bundleIdentifier != ownBundleIdentifier }
        return AppRulesView(offered: offered, reason: reason, rows: rows, running: running, severalDisplays: displays.count > 1,
                            // 1.1.1 touch-up (review fix): no phone wallpaper, unless a rule names it already.
                            wallpapers: wallpaperChoices.filter { entry in !entry.isPortrait || automation.appRules.contains { $0.target == entry.id } }
                                .map { ($0.id, $0.title) }, playlists: savedPlaylistNames,
                            profiles: automation.profiles.map(\.name), banner: appRuleBanner)
    }

    /// «Правило для приложения {name} сейчас активно и перекрывает ваши настройки обоев.»
    public var appRuleBanner: String? {
        guard let active = snapshot?.activeAppRule else { return nil }
        return AppRule.activeBanner(name: active.name)
    }

    private func targetTitle(action: AppRule.Action, target: String) -> String {
        action == .loadwallpaper ? (title(forKey: target) ?? target) : target
    }

    /// The bundle identifier of this application: its own windows are no rule's application.
    var ownBundleIdentifier: String { Bundle.main.bundleIdentifier ?? "local.driftglass.app" }

    /// The dialog «Горячие клавиши», in Wallpaper Engine's groups.
    public var hotkeysView: HotkeysView {
        let state = snapshot
        let offered = state?.can(RoundThreeCapability.hotkeys) == true
        let reason: String? = state == nil ? Text.hotkeysNeedAgent : (offered ? nil : Text.hotkeysNotInAgent)
        func row(_ key: Hotkey?, action: Hotkey.Action, title: String) -> HotkeyRow {
            let reported = key.flatMap { key in state?.hotkeys?.first { $0.action == key.action.rawValue && $0.keyCode == key.keyCode } }
            let words = reported.map { $0.registered ? Text.hotkeyRegistered : Text.hotkeyNotRegistered($0.error ?? "") }
            return HotkeyRow(action: action, title: title, keys: key.map(HotkeyText.keys), state: words)
        }
        let groups = HotkeyList.groups.filter { !$0.actions.allSatisfy(\.needsValue) }.map { group in
            HotkeysView.Group(title: group.title, rows: group.actions.filter { !$0.needsValue }.map { action in
                row(automation.hotkeys.first { $0.action == action && $0.value == nil }, action: action, title: action.title)
            })
        }
        let assigned = automation.hotkeys.filter { $0.action.needsValue }.map { key -> HotkeyRow in
            var made = row(key, action: key.action,
                           title: "\(key.action.title): \(key.title ?? (key.action == .wallpaper ? (title(forKey: key.value ?? "") ?? key.value ?? "") : key.value ?? ""))")
            made.value = key.value
            made.location = key.location
            return made
        }
        return HotkeysView(offered: offered, reason: reason, groups: groups, assigned: assigned, note: Text.hotkeysAssignedNote,
                           registrar: state?.hotkeyRegistrar, playlists: savedPlaylistNames, profiles: automation.profiles.map(\.name))
    }

    /// The profiles «Мониторы», the rules and the hot keys offer.
    public var profilesView: ProfilesView {
        let state = snapshot
        return ProfilesView(offered: state != nil, reason: state == nil ? Text.agentNotRunningError : nil, names: automation.profiles.map(\.name))
    }
}

/// How the dialog writes a combination: «⌃⌥⇧⌘» and the key's name on a US keyboard.
public enum HotkeyText {
    public static let keyNames: [Int: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M",
        45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'",
        43: ",", 47: ".", 44: "/", 42: "\\", 50: "`",
    ]

    public static func keys(_ hotkey: Hotkey) -> String {
        let order: [Hotkey.Modifier] = [.control, .option, .shift, .command]
        return order.filter { hotkey.modifiers.contains($0) }.map(\.symbol).joined() + (keyNames[hotkey.keyCode] ?? "#\(hotkey.keyCode)")
    }

    /// The modifiers of an AppKit event's flags (the dialog's own key field; no global monitor).
    public static func modifiers(command: Bool, option: Bool, control: Bool, shift: Bool) -> [Hotkey.Modifier] {
        var result: [Hotkey.Modifier] = []
        if control { result.append(.control) }
        if option { result.append(.option) }
        if shift { result.append(.shift) }
        if command { result.append(.command) }
        return result
    }
}
