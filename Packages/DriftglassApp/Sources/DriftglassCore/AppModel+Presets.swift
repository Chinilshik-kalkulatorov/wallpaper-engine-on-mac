import Foundation

// Increment 6, the window side: presets («Ваши пресеты»), «Применить ко всем обоям», «Сбросить»
// for properties and options together, the Workshop actions of the panel, and sound (the rule
// «Реакция на звук», the permission, the live level).

extension AppModel {
    // MARK: - Presets

    /// What a preset or a shared document holds of a wallpaper now: every settable property
    /// with the value in force, and the playback options the owner saved.
    func currentPresetValues(_ subject: SettingsSubject) -> (properties: [String: PropertyValue], options: OptionValues) {
        let shown = displaysShowing(folder: subject.folderPath).first?.wallpaper
        let declared: [PropertyDescription]
        if let shown, !shown.properties.isEmpty {
            declared = shown.properties
        } else if let declaration = subject.declaration {
            declared = declaration.applying(subject.saved.properties).properties
        } else {
            declared = []
        }
        var properties: [String: PropertyValue] = [:]
        for property in declared where property.settable {
            if let value = property.value { properties[property.name] = value }
        }
        if declared.isEmpty { properties = subject.saved.properties }
        return (properties, subject.saved.options)
    }

    /// «Сохранить…»: the wallpaper's property values and its options under a name.
    func savePreset(itemID: String, name: String) async {
        busyCount += 1
        changed()
        defer {
            busyCount -= 1
            changed()
        }
        await refreshAgentState()
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let values = currentPresetValues(subject)
        let saved = await library.run { try $0.savePreset(key: itemID, name: name, properties: values.properties, options: values.options) }
        await refreshPanel(itemID)
        switch saved {
        case .success(let replaced): say(Text.presetSaved(name.trimmingCharacters(in: .whitespacesAndNewlines), replaced: replaced))
        case .failure(let failure): fail(Text.presetNotSaved(Text.failure(failure)))
        }
    }

    func deletePreset(itemID: String, name: String) async {
        let result = await library.run { try $0.deletePreset(key: itemID, name: name) }
        await refreshPanel(itemID)
        switch result {
        case .success: say(Text.presetDeleted(name))
        case .failure(let failure): fail(Text.presetNotSaved(Text.failure(failure)))
        }
    }

    /// «Загрузить» → a saved preset of this wallpaper.
    func loadPreset(itemID: String, name: String) async {
        guard case .success(let presets) = await library.run({ try $0.presets(key: itemID) }),
              let preset = presets.first(where: { $0.name.lowercased() == name.lowercased() }) else {
            fail(Text.presetGone(name))
            return
        }
        await applyPresetValues(itemID: itemID, properties: preset.properties, options: preset.options, unknownOptions: [], label: Text.presetLabel(preset.name),
                                madeFor: nil)
    }

    /// «Загрузить» → from a file or from the clipboard: the text of a shared document.
    func loadPresetText(itemID: String, text: String, from source: PresetSource) async {
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let document: PresetDocument
        do {
            document = try PresetDocument.read(text)
        } catch {
            // Round 2: not the document of before. Wallpaper Engine's flat JSON, or Base64 of
            // it, is read too; a text that is neither is refused with the words of before.
            let declared = subject.declaration?.properties.map(\.name) ?? []
            if case .success(let pasted) = LibraryService.readPreset(text, declared: declared.isEmpty ? nil : Set(declared)), !pasted.isOwnDocument,
               !pasted.isEmpty {
                var properties = subject.saved.properties
                for (name, value) in pasted.properties { properties[name] = value }
                await applyPresetValues(itemID: itemID, properties: properties, options: pasted.options.filled(from: subject.saved.options),
                                        unknownOptions: [], label: Text.presetDocumentLabel(source, name: nil), madeFor: nil)
                if !pasted.skipped.isEmpty, let said = message, !said.text.isEmpty {
                    report(said.text + " " + Text.sharedPresetSkipped(pasted.skipped), isError: true)
                }
                return
            }
            fail(Text.presetDocumentNotLoaded(source, error.text))
            return
        }
        // Made for another wallpaper: said, and loaded all the same (what does not fit is skipped).
        var madeFor: String?
        if let id = document.workshopID, subject.workshop?.workshopID != id {
            madeFor = document.wallpaperTitle ?? id
        } else if document.workshopID == nil, let title = document.wallpaperTitle, title != subject.title {
            madeFor = title
        }
        await applyPresetValues(itemID: itemID, properties: document.properties, options: document.options, unknownOptions: document.unknownOptions,
                                label: Text.presetDocumentLabel(source, name: document.name), madeFor: madeFor)
    }

    /// Makes a preset's values the wallpaper's own: what is saved for it is replaced, and where
    /// it shows on its own it is shown again with them (a display that plays a playlist gets the
    /// playlist again). A value the wallpaper does not declare is skipped and named.
    func applyPresetValues(itemID: String, properties: [String: PropertyValue], options: OptionValues, unknownOptions: [String], label: String,
                           madeFor: String?) async {
        busyCount += 1
        changed()
        defer {
            busyCount -= 1
            changed()
        }
        await refreshAgentState()
        guard let before = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        var accepted = properties
        var skipped: [String] = []
        var unchecked: [String] = []
        if before.declaration == nil, !properties.isEmpty {
            // Nothing here says which properties this wallpaper declares (its project.json cannot
            // be read): what the agent lists for it while it shows decides, and without that no
            // property value is loaded (the options still are).
            let listed = displaysShowing(folder: before.folderPath).first?.wallpaper?.properties.filter(\.settable) ?? []
            if listed.isEmpty {
                accepted = [:]
                unchecked = properties.keys.sorted()
            } else {
                accepted = [:]
                for (name, value) in properties {
                    guard let property = listed.first(where: { $0.name == name }) else {
                        skipped.append(name)
                        continue
                    }
                    accepted[name] = PropertyDescription.typed(value, type: property.type) ?? value
                }
                skipped.sort()
            }
        } else if let declaration = before.declaration {
            // Values written as text where a number or a flag is declared are typed first.
            var typed: [String: PropertyValue] = [:]
            for (name, value) in properties {
                let type = declaration.properties.first { $0.name == name }?.type ?? ""
                typed[name] = PropertyDescription.typed(value, type: type) ?? value
            }
            let fitted = declaration.applying(typed)
            accepted = fitted.accepted
            skipped = fitted.dropped
        }
        // Options of a kind of wallpaper that never takes them are kept (they do nothing), and
        // so are names this agent does not know: the next `set` leaves them out.
        let warn = !unchecked.isEmpty
        await replaceSettings(itemID: itemID, before: before, properties: accepted, options: options, warning: warn) { done, later in
            var parts = [Text.presetLoaded(label, displays: done)]
            if let madeFor { parts.append(Text.presetMadeForAnother(madeFor)) }
            if !skipped.isEmpty { parts.append(Text.presetValuesNotDeclared(skipped)) }
            if !unchecked.isEmpty { parts.append(Text.presetPropertiesUnchecked(unchecked)) }
            if !unknownOptions.isEmpty { parts.append(Text.presetOptionsUnknown(unknownOptions)) }
            if later > 0 { parts.append(Text.playlistTakesLater(displays: later)) }
            return parts.joined(separator: " ")
        }
    }

    /// «Сбросить»: the wallpaper's properties and its options back to their defaults.
    func resetAll(itemID: String) async {
        busyCount += 1
        changed()
        defer {
            busyCount -= 1
            changed()
        }
        await refreshAgentState()
        guard let before = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let showing = displaysShowing(folder: before.folderPath)
        let overridden = showing.contains { $0.wallpaper?.propertyOverrides.isEmpty == false || !($0.wallpaper?.optionsSet?.isEmpty ?? true) }
        // Round 3: «Сбросить» of a web wallpaper also empties the page's own storage (its local
        // storage, IndexedDB, cookies of its own), for an agent that lists `reset-web-storage`.
        var storage: String?
        if before.shownKind == .web, let folder = before.folderPath, snapshot?.can(RoundThreeCapability.resetWebStorage) == true,
           let clear = try? AgentRequest.resetWebStorage(path: folder) {
            switch await request(clear) {
            case .success(let reply):
                if let state = reply.state { agent = .running(state) }
                storage = reply.ok ? Text.webStorageCleared : Text.webStorageNotCleared(refusalText(reply))
            case .failure(let error):
                storage = Text.webStorageNotCleared(error.description)
            }
        }
        guard !before.saved.properties.isEmpty || !before.saved.options.isEmpty || overridden else {
            if let storage { say(storage) } else { say(Text.resetAllNothing) }
            return
        }
        await replaceSettings(itemID: itemID, before: before, properties: [:], options: OptionValues()) { done, later in
            [Text.resetAllDone(displays: done), later > 0 ? Text.playlistTakesLater(displays: later) : nil, storage].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// Saves new property values and options for a wallpaper (the sound, the network switch and
    /// the engine stay), and shows it again where it shows on its own.
    private func replaceSettings(itemID: String, before: SettingsSubject, properties: [String: PropertyValue], options: OptionValues,
                                 warning: Bool = false, text: (_ done: Int, _ later: Int) -> String) async {
        let saved = await library.run { try $0.changeSettings(key: itemID) { settings in
            settings.properties = properties
            settings.options = options
        } }
        if case .failure(let failure) = saved {
            fail(Text.settingsNotSaved(Text.failure(failure)))
            await refreshPanel(itemID)
            return
        }
        markPlaylists(holding: itemID)
        var subject = before
        subject.saved.properties = properties
        subject.saved.options = options
        let showing = displaysShowing(folder: before.folderPath)
        var done = 0
        for display in showing where display.playlist == nil {
            let result = await setAgain(subject, display: display)
            guard case .success(let reply) = result, reply.ok else {
                _ = conclude(result, success: "")
                await refreshPanel(itemID)
                return
            }
            if let state = reply.state { agent = .running(state) }
            done += 1
        }
        await refreshPanel(itemID)
        let words = text(done, showing.filter { $0.playlist != nil }.count)
        if warning { report(words, isError: true) } else { say(words) }
    }

    /// The question «Сбросить» of «Ваши пресеты» asks first: what will be lost. nil when the
    /// panel shows another wallpaper.
    public func resetAllQuestion(itemID: String) -> (title: String, text: String)? {
        guard let subject = settingsSubject, subject.key == itemID else { return nil }
        let options = OptionName.allCases.filter { subject.saved.options[$0] != nil }
        return (Text.resetAllQuestion(title: subject.title), Text.resetAllText(properties: subject.saved.properties.count, options: options))
    }

    /// The question «Применить ко всем обоям» asks first: exactly what is copied.
    public func applyToAllQuestion(itemID: String) -> String? {
        guard let subject = settingsSubject, subject.key == itemID else { return nil }
        return Text.applyToAllQuestion(title: subject.title, options: subject.saved.options.keeping(OptionName.shared), count: totalCount)
    }

    /// «Применить ко всем обоям» (after the owner confirmed): this wallpaper's rate, colour
    /// settings, filter, parallax, scaling and flip become every wallpaper's saved options. Each
    /// display that shows a wallpaper on its own gets them at once (`set-options` with the names
    /// its agent takes); playlists are handed over again. A wallpaper's own properties are never
    /// copied to another.
    func applyOptionsToAll(itemID: String) async {
        busyCount += 1
        changed()
        defer {
            busyCount -= 1
            changed()
        }
        await refreshAgentState()
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let shared = subject.saved.options.keeping(OptionName.shared)
        let result = await library.run { service -> (changed: Int, keys: [String]) in
            (try service.applyOptionsToAll(shared), try service.allKeys())
        }
        guard case .success(let outcome) = result else {
            if case .failure(let failure) = result { fail(Text.settingsNotSaved(Text.failure(failure))) }
            return
        }
        for key in outcome.keys { markPlaylists(holding: key) }
        var live = 0
        var refusals: [String] = []
        if let snapshot, snapshot.can("options") {
            for display in displays where display.playlist == nil {
                guard let wallpaper = display.wallpaper else { continue }
                var values: [String: PropertyValue] = [:]
                var reset: [OptionName] = []
                for name in OptionName.shared where snapshot.knows(name) {
                    // Only what this renderer takes for this wallpaper.
                    if let support = wallpaper.optionSupport[name], support == .none { continue }
                    if !name.isLegacy, wallpaper.optionSupport[name] == nil, wallpaper.options?[name] == nil { continue }
                    if let value = shared[name] { values[name.rawValue] = value } else if wallpaper.optionsSet?.contains(name) == true { reset.append(name) }
                }
                guard !values.isEmpty || !reset.isEmpty else { continue }
                var fields: [String: Any] = [:]
                for (key, value) in values { fields[key] = value.jsonObject }
                for name in reset { fields[name.rawValue] = NSNull() }
                guard let change = try? AgentRequest(name: "set-options", fields: ["options": fields, "display": Int(display.id)]) else { continue }
                let result = await request(change)
                if case .success(let reply) = result, reply.ok {
                    if let state = reply.state { agent = .running(state) }
                    live += 1
                } else {
                    // Saved all the same; the display plays what it played. Said, with the agent's words.
                    let words: String
                    switch result {
                    case .success(let reply): words = Text.agentRefusal(code: reply.code, words: reply.error)
                    case .failure(let failure): words = "\(failure)"
                    }
                    refusals.append(Text.appliedToAllRefusal(display: displayName(display.id), words: DisplayText.clean(words, limit: 300)))
                }
            }
        }
        await refreshPanel(itemID)
        await reloadLibrary(report: false)
        let done = Text.appliedToAll(changed: outcome.changed, total: outcome.keys.count, displays: live)
        if refusals.isEmpty {
            say(done)
        } else {
            report(done + " " + Text.appliedToAllRefused(refusals), isError: true)
        }
    }

    // MARK: - The Workshop actions of the panel

    /// The Workshop details of the wallpaper in the panel, when it is a Workshop file.
    private func workshopSubject(_ itemID: String) async -> (SettingsSubject, WorkshopDetails)? {
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return nil
        }
        guard let details = subject.workshop else {
            fail(Text.notAWorkshopFile)
            return nil
        }
        return (subject, details)
    }

    /// «Открыть в Мастерской»: the item page in the tab «Мастерская».
    func openInWorkshop(itemID: String) async {
        guard let (_, details) = await workshopSubject(itemID) else { return }
        showInWorkshop(workshopSite.itemAddress(details.workshopID))
    }

    /// «Скопировать ссылку».
    func copyWorkshopLink(itemID: String) async {
        guard let (_, details) = await workshopSubject(itemID) else { return }
        let link = WorkshopSite.publicItemAddress(details.workshopID)
        guard let copyText, copyText(link) else {
            fail(Text.copyFailed)
            return
        }
        say(Text.workshopLinkCopied(link))
    }

    /// «Отписаться в Steam…»: Steam shows the item's page, where the owner unsubscribes himself.
    /// The application unsubscribes nothing, and this happens only on his click.
    func unsubscribeInSteam(itemID: String) async {
        guard let (_, details) = await workshopSubject(itemID) else { return }
        guard let address = WorkshopSite.steamClientItemAddress(details.workshopID), let openAddress else {
            fail(Text.steamPageNotOpened)
            return
        }
        if openAddress(address) {
            say(Text.steamPageOpened)
        } else {
            fail(Text.steamPageNotOpened)
        }
    }

    /// «Другие работы автора»: the author's Workshop files of Wallpaper Engine, in the tab.
    func showAuthorWorks(itemID: String) async {
        guard let (_, details) = await workshopSubject(itemID) else { return }
        // 1.1.1 touch-up: the item page the details read names the author when the library does not.
        let page = installedItemPages[details.workshopID]
        let author = details.author ?? page?.creator
        guard let author, author.utf8.count == 17, author.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            fail(Text.authorUnknown)
            return
        }
        let name = (page?.authorName ?? details.authorName).map { DisplayText.clean($0, limit: 80) }.flatMap { $0.isEmpty ? nil : $0 } ?? author
        // 1.1.1 touch-up (the owner's word): the author's works open in the grid of «Мастерская»,
        // as a click on an author there does. The Steam page used to load behind the grid, unseen.
        showWorkshopPane?()
        await showRelated(.author(steamID: author, name: name, sort: .newest))
    }

    /// «Пресеты Мастерской»: the Workshop's search for presets of this wallpaper, in the tab.
    func showWorkshopPresets(itemID: String) async {
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        // 1.1.1 touch-up: a Workshop file's presets show in the grid of «Мастерская» (a preset has
        // none of its own: it keeps the search by title, review fix).
        if subject.kind != .preset, let id = subject.workshop?.workshopID ?? items.first(where: { $0.id == itemID })?.workshopID {
            showWorkshopPane?()
            await showRelated(.presets(workshopID: id, title: subject.title))
            return
        }
        guard let address = workshopSite.presetSearchAddress(title: subject.title) else {
            fail(Text.presetSearchImpossible)
            return
        }
        showInWorkshop(address)
    }

    func showInWorkshop(_ address: URL) {
        guard let showWorkshopAddress else {
            fail(Text.workshopTabUnavailable)
            return
        }
        // 1.1.1 touch-up: a Steam page shows in the tab (with «К сетке»), not behind the grid.
        if !workshop.showsSteamPages {
            workshop.showsSteamPages = true
            changed()
        }
        showWorkshopAddress(address)
    }

    // MARK: - Sound

    /// The words of «Реакция на звук» in the rules sheet.
    public var audioView: AudioView {
        guard let snapshot else { return AudioView(available: false, reason: Text.audioNeedsAgent) }
        guard snapshot.can("audio") else { return AudioView(available: false, reason: Text.audioNotInAgent) }
        let status = snapshot.audio
        let rule = snapshot.rules?.audio ?? status?.rule
        var view = AudioView(available: true, reason: nil)
        view.ruleOn = rule.map { $0 == "on" }
        view.state = Text.audioState(status, rule: rule)
        view.detail = status.map { Text.audioDetail($0) }
        view.permissionDenied = status?.permission == "denied"
        // Not while a request is out, and not when macOS has already said no: it would ask
        // nothing then (the owner turns it on in System Settings).
        view.asking = askingAudioPermission
        view.canAskPermission = (status.map { $0.permission != "granted" } ?? true) && !view.permissionDenied && !askingAudioPermission
        view.offersSettings = status?.permission != "granted"
        return view
    }

    /// The level of the newest spectrum for one display while capture runs and the display asks
    /// for sound; nil otherwise (no level is drawn, no timer runs).
    public func liveLevel(display: UInt32) -> Double? {
        guard let audio = snapshot?.audio, audio.capturing else { return nil }
        let reads = displays.first { $0.id == display }?.wallpaper?.readsAudio == true
        guard audio.demand.contains(display) || reads else { return nil }
        return audio.level
    }

    /// True while a live level is to be drawn somewhere: the window's quick look runs only then.
    public var needsLiveLevel: Bool { displays.contains { liveLevel(display: $0.id) != nil } }

    /// The quick look while capture runs: a status, the state taken, and only the levels drawn
    /// again (`onAudioLevel`). Nothing else of the model follows from it.
    public func refreshAudioLevel() async {
        guard case .success(let reply) = await send(.status, timeout: 1), let state = reply.state else { return }
        agent = .running(state)
        onAudioLevel?()
    }

    /// «Запросить разрешение»: on the owner's click only. The agent has its helper ask macOS,
    /// and the reply carries the outcome.
    func requestAudioPermission() async {
        await refreshAgentState()
        guard let snapshot else {
            fail(Text.audioNeedsAgent)
            return
        }
        guard snapshot.can("audio") else {
            fail(Text.audioNotInAgent)
            return
        }
        guard !askingAudioPermission else { return }
        askingAudioPermission = true
        changed()
        let result = await request(.audioPermission)
        askingAudioPermission = false
        changed()
        switch result {
        case .success(let reply) where reply.ok:
            if let state = reply.state { agent = .running(state) }
            say(Text.audioPermissionOutcome(reply.audioPermission))
        default:
            _ = conclude(result, success: "")
        }
    }

    /// «Открыть Системные настройки»: System Settings at Privacy & Security, Screen &
    /// System Audio Recording. Only on the owner's click.
    func openAudioSettings() {
        guard let address = URL(string: AppModel.audioSettingsAddress), let openAddress, openAddress(address) else {
            fail(Text.audioSettingsNotOpened)
            return
        }
        say(Text.audioSettingsOpened)
    }

    /// The pane «Screen & System Audio Recording» of Privacy & Security. The anchor
    /// `Privacy_AudioCapture` is the one System Settings of macOS 26.5.2 lists for «Allow
    /// applications to record your system audio» (its `PrivacySecurity.searchTerms`, in the
    /// extension whose legacy identifier is `com.apple.preference.security` and which allows the
    /// `x-apple.systempreferences` scheme); read from the files, not opened by any test.
    public static let audioSettingsAddress = "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
}

/// Where a shared document came from.
public enum PresetSource: Sendable, Equatable {
    case file(String)
    case clipboard
}

/// «Реакция на звук» in the rules sheet.
public struct AudioView: Equatable, Sendable {
    /// False without an agent or with one that does not list `audio`; `reason` says which.
    public var available: Bool
    public var reason: String?
    /// The rule; nil when the agent does not report it.
    public var ruleOn: Bool?
    /// The state in words: слушаю, ждёт разрешения, нет разрешения, выключено, никакие обои
    /// сейчас не слушают.
    public var state: String = ""
    /// Source, helper, format and the last error, for the tooltip and the line below.
    public var detail: String?
    public var canAskPermission = false
    public var permissionDenied = false
    /// «Открыть Системные настройки» is offered while the permission is not confirmed. macOS
    /// keeps the permission for Driftglass.app, not for the helper that records, so the helper
    /// cannot read a refusal: only sound that arrives proves the grant (seen on 2026-11-29: the
    /// prompt never came, and the owner switched Driftglass on in System Settings himself).
    public var offersSettings = false
    /// A request is out; the button waits for its reply.
    public var asking = false

    public init(available: Bool, reason: String?) {
        self.available = available
        self.reason = reason
    }
}
