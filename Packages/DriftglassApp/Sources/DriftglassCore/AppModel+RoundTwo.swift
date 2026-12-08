import Foundation
import LibraryKit

// Increment 11, round 2: what is left of "the window as Wallpaper Engine" besides the tab
// «Установлено», the strip and the window «Настройки»: Windows' «stop» and «play», «Удалить
// обои» of «Мониторы», the dialog «Безопасный запуск», «Открыть оффлайн обои», «Применить ко
// всем» with a box per option, «Поделиться пресетом» in Wallpaper Engine's flat JSON, and the
// file the agent's menu reads (`agent-catalog.json`).

/// The dialog «Безопасный запуск»: the agent did not restore the saved wallpapers at its start.
public struct SafeStartQuestion: Equatable, Sendable {
    /// The agent's reason, in its own words.
    public var reason: String
    /// «Защита от сбоев» as it is now.
    public var protect: Bool
    /// False for an agent without the rule: the box is not shown.
    public var offersProtection: Bool
}

/// One box of «Применить ко всем обоям».
public struct ApplyToAllRow: Equatable, Sendable, Identifiable {
    /// The option's name (`SharedOption`, which is also the `OptionName`).
    public var id: String
    public var label: String
    /// The value of this wallpaper that would be copied, in words.
    public var value: String
    /// Ticked when the dialog opens (everything but the rate, as in Wallpaper Engine).
    public var checked: Bool
}

public struct ApplyToAllView: Equatable, Sendable {
    public var itemID: String
    public var title: String
    public var rows: [ApplyToAllRow]
    /// How many wallpapers the library holds, and how many are chosen in the grid.
    public var total: Int
    public var selection: [String]
}

/// «Поделиться пресетом»: the text the dialog shows.
public struct SharedPresetView: Equatable, Sendable {
    public var itemID: String
    public var title: String
    /// Wallpaper Engine's flat JSON of every current value.
    public var json: String
    /// Options that have no row in Wallpaper Engine's JSON and are not in the text.
    public var notWritten: [String]
    /// Grows with every text made, so that the window shows a new dialog for each.
    public var serial: Int
}

/// Builds and writes `agent-catalog.json`.
public enum CatalogueFile {
    public static let name = "agent-catalog.json"
    /// The agent reads at most 4 MiB; the file stays below that with room to spare.
    public static let maximumBytes = 3 << 20

    /// The JSON text. Playlists that would take the file over the limit are left out from the end.
    public static func encode(playlists: [(name: String, playlist: [String: Any])], recent: [(title: String, payload: [String: Any])],
                              profiles: [(name: String, profile: [String: Any])] = []) -> Data {
        var kept = playlists
        while true {
            var object: [String: Any] = [
                "playlists": kept.map { ["name": $0.name, "playlist": $0.playlist] as [String: Any] },
                "recent": recent.map { ["title": $0.title, "kind": "wallpaper", "payload": $0.payload] as [String: Any] },
            ]
            // Round 3 (capability `profiles`): «Сохраненные профили» of the tray, and what the
            // application rules and the hot keys load by name.
            if !profiles.isEmpty { object["profiles"] = profiles.map { ["name": $0.name, "profile": $0.profile] as [String: Any] } }
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
            if data.count <= maximumBytes || kept.isEmpty { return data }
            kept.removeLast()
        }
    }

    /// Writes the file for its owner alone (0600), through a temporary file of the same folder
    /// that is renamed into place. Throws a text that says what failed.
    public static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(name).\(getpid()).\(UInt32.random(in: 0...UInt32.max)).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw CatalogueWriteError(text: String(cString: strerror(errno))) }
        var failure: String?
        data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = String(cString: strerror(errno))
                    return
                }
                offset += written
            }
        }
        if failure == nil, fchmod(descriptor, 0o600) != 0 { failure = String(cString: strerror(errno)) }
        if failure == nil { fsync(descriptor) }
        close(descriptor)
        if failure == nil, rename(temporary.path, url.path) != 0 { failure = String(cString: strerror(errno)) }
        if let failure {
            unlink(temporary.path)
            throw CatalogueWriteError(text: failure)
        }
    }
}

public struct CatalogueWriteError: Error, Equatable, Sendable {
    public var text: String
}

extension AppModel {
    func executeRoundTwo(_ action: Action) async {
        switch action {
        case .stopPlayback(let display):
            await stopOrPlay(.stopPlayback(display: display), success: Text.donePlaybackStopped)
        case .play(let display):
            await stopOrPlay(.play(display: display), success: Text.donePlaybackStarted)
        case .removeWallpaper(let display):
            await removeWallpaper(display: display)
        case .safeStartAnswer(let restore, let protect):
            await answerSafeStart(restore: restore, protect: protect)
        case .openOffline(let paths):
            await openOffline(paths)
        case .applySharedToAll(let itemID, let options, let selection):
            await applySharedToAll(itemID: itemID, options: options, selection: selection)
        case .copySharedPreset(let itemID, let text):
            await copySharedPreset(itemID: itemID, text: text)
        case .applySharedPreset(let itemID, let text):
            await applySharedPreset(itemID: itemID, text: text)
        default:
            break
        }
    }

    // MARK: - Windows' «stop» and «play»; «Удалить обои»

    /// Whether the agent takes `stop-playback` and `play`.
    public var offersStopPlay: Bool { snapshot?.can("stop-play") == true }

    private func stopOrPlay(_ change: AgentRequest, success: String) async {
        guard let snapshot else {
            fail(Text.agentNotRunningError)
            return
        }
        guard snapshot.can("stop-play") else {
            fail(Text.stopPlayNotInAgent)
            return
        }
        _ = conclude(await request(change), success: success)
    }

    /// «Удалить обои» of «Мониторы»: the wallpaper leaves the display at once (`stop`). The
    /// display's playlist stays in the library with its entries, presets, markers and settings:
    /// nothing he built is deleted without a question, and the strip plays it again at its
    /// next change or at a click on a thumbnail. Only a hand-over still waiting for the
    /// wallpapers to answer is dropped, so that the display stays empty.
    private func removeWallpaper(display: UInt32?) async {
        let keys: [String]
        if let display {
            keys = displays.filter { $0.id == display }.map(AppModel.monitorKey)
        } else {
            keys = displays.map(AppModel.monitorKey)
        }
        guard conclude(await request(.stop(display: display)), success: Text.doneStopped) else { return }
        for key in keys {
            stripsToResend.remove(key)
            stripsToStart.remove(key)
        }
        changed()
    }

    // MARK: - «Безопасный запуск»

    /// The question the window asks when the agent says that it skipped the restore and takes
    /// `restore`; nil otherwise, and once it was answered for this start of the agent.
    public var safeStart: SafeStartQuestion? {
        guard let snapshot, let reason = snapshot.restoreSkipped, !reason.isEmpty, snapshot.can("stop-play"), snapshot.pid != safeStartAnsweredFor else { return nil }
        let rule = snapshot.can("playback-rules") ? snapshot.rules?.value(of: .safeMode) : nil
        var protect = true
        if case .bool(let flag)? = rule { protect = flag }
        return SafeStartQuestion(reason: reason, protect: protect, offersProtection: rule != nil)
    }

    /// «ОК» shows the saved wallpapers again (`restore`); «Отмена» stays without them. The box
    /// «Защита от сбоев», when it was taken out, switches the rule off. «ОК» sends `restore`
    /// whatever became of the box: a refused change of the rule is said on its own after it.
    /// When `restore` itself could not reach the agent, the question is asked again at the
    /// next status that still reports the skipped restore.
    private func answerSafeStart(restore: Bool, protect: Bool) async {
        guard let question = safeStart else { return }
        let pid = snapshot?.pid
        safeStartAnsweredFor = pid
        // Asked about here: the plain message about the skipped restore is not said as well.
        restoreSkippedSaidFor = pid
        changed()
        var words: [String] = []
        var boxFailure: String?
        if question.offersProtection, protect != question.protect {
            if let change = try? AgentRequest.setRules(["safeMode": .bool(protect)]) {
                switch await request(change) {
                case .success(let reply) where reply.ok:
                    if let state = reply.state { agent = .running(state) }
                    words.append(protect ? Text.safeModeOn : Text.safeModeOff)
                case .success(let reply):
                    if let state = reply.state { agent = .running(state) }
                    boxFailure = Text.safeModeNotChanged(refusalText(reply))
                case .failure(let error):
                    if error.meansNotRunning { agent = .notRunning }
                    boxFailure = Text.safeModeNotChanged(error.description)
                }
            } else {
                boxFailure = Text.safeModeNotChanged(Text.requestNotEncodable("set-rules"))
            }
        }
        guard restore else {
            let text = ([Text.safeStartDeclined] + words + [boxFailure].compactMap { $0 }).joined(separator: " ")
            if boxFailure == nil { say(text) } else { fail(text) }
            return
        }
        let result = await request(.restore)
        _ = conclude(result, success: ([Text.safeStartRestored] + words).joined(separator: " "), successIsWarning: boxFailure != nil)
        if let boxFailure { fail([message?.text, boxFailure].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")) }
        // The request never reached the agent: «ОК» was not carried out, so it is asked again.
        if case .failure = result, safeStartAnsweredFor == pid {
            safeStartAnsweredFor = nil
            changed()
        }
    }

    // MARK: - «Открыть оффлайн обои»

    /// The files or folders become wallpapers of the library («Мои обои»), and the first of them
    /// is shown on the target display.
    private func openOffline(_ paths: [String]) async {
        let keys = await addPaths(paths)
        guard let first = keys.first else { return }
        let imported = message
        if !items.contains(where: { $0.id == first }) { await loadWallpaperChoices() }
        guard (items + wallpaperChoices).contains(where: { $0.id == first && $0.isPresent }) else { return }
        await execute(.apply(itemID: first, display: targetDisplay))
        // What the import said stays in front of what showing it said.
        if let imported, let shown = message, shown.serial != imported.serial, !imported.text.isEmpty {
            let text = imported.text + " " + shown.text
            if shown.isError || imported.isError { fail(text) } else { say(text) }
        }
    }

    // MARK: - «Применить ко всем обоям»

    /// What the dialog shows: a box for every shared option this wallpaper has a control for,
    /// with the value that would be copied. nil when the panel shows another wallpaper.
    public func applyToAllView(itemID: String, selection: [String]) -> ApplyToAllView? {
        guard let view = settingsView, view.itemID == itemID, let subject = settingsSubject else { return nil }
        let present = Set(view.playback.presentRows.map(\.name))
        let rows = SharedOption.allCases.compactMap { shared -> ApplyToAllRow? in
            guard let name = OptionName(rawValue: shared.rawValue), present.contains(name), let row = view.playback.row(name) else { return nil }
            // What is copied is what the wallpaper plays with: his choice, or the default.
            let value = subject.effectiveOptions[name] ?? row.value
            return ApplyToAllRow(id: shared.rawValue, label: Text.optionLabel(name), value: Text.optionValue(name, value), checked: shared.checkedByDefault)
        }
        return ApplyToAllView(itemID: itemID, title: subject.title, rows: rows, total: installed.totalCount > 0 ? installed.totalCount : totalCount,
                              selection: selection.filter { $0 != itemID } + [itemID])
    }

    /// The ticked options of this wallpaper become every wallpaper's and the defaults for new
    /// ones («Обновить все обои и значения по умолчанию»), or the chosen wallpapers' («Обновить
    /// выбранные обои»). Displays that show a wallpaper of the scope on its own get them at
    /// once; the playlists that hold one are handed over again.
    private func applySharedToAll(itemID: String, options: [String], selection: [String]?) async {
        let names = Set(options.compactMap(SharedOption.init(rawValue:)))
        guard !names.isEmpty else {
            fail(Text.applyToAllNothingTicked)
            return
        }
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
        let result = await library.run { try $0.applyToAll(names, from: itemID, selection: selection) }
        guard case .success(let outcome) = result else {
            if case .failure(let failure) = result { fail(Text.settingsNotSaved(Text.failure(failure))) }
            return
        }
        for key in outcome.keys { markPlaylists(holding: key) }
        // The displays that show a wallpaper of the scope on its own take the values at once.
        let optionNames = names.compactMap { OptionName(rawValue: $0.rawValue) }
        let shared = subject.effectiveOptions.keeping(optionNames)
        var folders: Set<String>?
        if selection != nil {
            let scope = Set(outcome.keys)
            folders = Set((items + wallpaperChoices).filter { scope.contains($0.id) }.compactMap(\.folderPath))
            if let own = subject.folderPath { folders?.insert(own) }
        }
        var live = 0
        var refusals: [String] = []
        if let snapshot, snapshot.can("options") {
            for display in displays where display.playlist == nil {
                guard let wallpaper = display.wallpaper, folders.map({ wallpaper.source.map($0.contains) ?? false }) ?? true else { continue }
                var fields: [String: Any] = [:]
                for name in optionNames where snapshot.knows(name) {
                    if let support = wallpaper.optionSupport[name], support == .none { continue }
                    if !name.isLegacy, wallpaper.optionSupport[name] == nil, wallpaper.options?[name] == nil { continue }
                    if let value = shared[name] {
                        fields[name.rawValue] = value.jsonObject
                    } else if wallpaper.optionsSet?.contains(name) == true {
                        fields[name.rawValue] = NSNull()
                    }
                }
                guard !fields.isEmpty, let change = try? AgentRequest(name: "set-options", fields: ["options": fields, "display": Int(display.id)]) else { continue }
                let answer = await request(change)
                if case .success(let reply) = answer, reply.ok {
                    if let state = reply.state { agent = .running(state) }
                    live += 1
                } else {
                    let words: String
                    switch answer {
                    case .success(let reply): words = Text.agentRefusal(code: reply.code, words: reply.error)
                    case .failure(let failure): words = "\(failure)"
                    }
                    refusals.append(Text.appliedToAllRefusal(display: displayName(display.id), words: DisplayText.clean(words, limit: 300)))
                }
            }
        }
        await refreshPanel(itemID)
        await reloadLibrary(report: false)
        let done = Text.sharedAppliedToAll(options: optionNames.count, changed: outcome.changed, total: outcome.keys.count, displays: live,
                                           defaults: selection == nil)
        if refusals.isEmpty { say(done) } else { report(done + " " + Text.appliedToAllRefused(refusals), isError: true) }
    }

    // MARK: - «Поделиться пресетом»

    /// The names the wallpaper declares, in its own order, when they are known.
    private func declaredNames(_ subject: SettingsSubject) -> [String] {
        if let shown = displaysShowing(folder: subject.folderPath).first?.wallpaper, !shown.properties.isEmpty { return shown.properties.map(\.name) }
        return subject.declaration?.properties.map(\.name) ?? []
    }

    /// Wallpaper Engine's flat JSON of everything this wallpaper plays with now.
    func sharedJSON(_ subject: SettingsSubject) -> (json: String, notWritten: [String]) {
        let values = currentPresetValues(subject)
        // Every built-in row the panel shows for this wallpaper is written with the value in
        // force, also one he never touched, as Wallpaper Engine writes every current value.
        var options = subject.effectiveOptions
        let rows = playbackView(subject: subject, kind: subject.shownKind, showing: displaysShowing(folder: subject.folderPath)).presentRows
        for row in rows where options[row.name] == nil && row.name != .fps && row.name != .background { options[row.name] = row.value }
        return LibraryService.sharedJSON(properties: values.properties, order: declaredNames(subject), options: options)
    }

    /// «Поделиться JSON'ом»: the text for the dialog «Поделиться пресетом».
    func makeSharedPreset(itemID: String) async {
        await refreshAgentState()
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let shared = sharedJSON(subject)
        sharedPreset = SharedPresetView(itemID: itemID, title: subject.title, json: shared.json,
                                        notWritten: shared.notWritten.compactMap { OptionName(rawValue: $0).map(Text.optionLabel) ?? $0 },
                                        serial: (sharedPreset?.serial ?? 0) + 1)
        changed()
    }

    /// The window closed the dialog.
    public func closeSharedPreset() {
        guard sharedPreset != nil else { return }
        sharedPreset = nil
        changed()
    }

    /// «Копировать»: Base64 of the JSON, as Wallpaper Engine puts it on the clipboard. `text`:
    /// what the dialog's field holds, checked as «ОК» checks it; a text that is Base64 already
    /// goes as it is. nil: the values in force.
    private func copySharedPreset(itemID: String, text: String?) async {
        let json: String
        if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                fail(Text.sharedPresetEmpty)
                return
            }
            switch LibraryService.readPreset(trimmed, declared: nil) {
            case .failure(let failure):
                fail(Text.sharedPresetNotRead(Text.failure(failure)))
                return
            case .success(let pasted):
                guard !pasted.wasBase64 else {
                    guard let copyText, copyText(trimmed) else {
                        fail(Text.copyFailed)
                        return
                    }
                    say(Text.presetCopiedBase64)
                    return
                }
                json = text
            }
        } else {
            await refreshAgentState()
            guard let subject = await subject(for: itemID) else {
                fail(Text.itemGone)
                return
            }
            json = sharedJSON(subject).json
        }
        guard let copyText, copyText(LibraryService.base64(json)) else {
            fail(Text.copyFailed)
            return
        }
        say(Text.presetCopiedBase64)
    }

    /// «Вставить» and «ОК» with a changed text: the JSON (or Base64 of it, or the own document of
    /// before) is applied as a preset.
    private func applySharedPreset(itemID: String, text: String) async {
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let declared = declaredNames(subject)
        switch LibraryService.readPreset(text, declared: declared.isEmpty ? nil : Set(declared)) {
        case .failure(let failure):
            fail(Text.sharedPresetNotRead(Text.failure(failure)))
        case .success(let pasted):
            guard !pasted.isEmpty else {
                fail(Text.sharedPresetEmpty)
                return
            }
            // Only what the text names changes: the other options stay as he has them.
            let options = pasted.options.filled(from: subject.saved.options)
            var properties = subject.saved.properties
            for (name, value) in pasted.properties { properties[name] = value }
            await applyPresetValues(itemID: itemID, properties: properties, options: options, unknownOptions: [],
                                    label: Text.sharedPresetLabel(base64: pasted.wasBase64), madeFor: nil)
            if !pasted.skipped.isEmpty, let said = message, !said.text.isEmpty {
                report(said.text + " " + Text.sharedPresetSkipped(pasted.skipped), isError: true)
            }
        }
    }

    // MARK: - The agent's menu (`agent-catalog.json`)

    /// Writes the file a moment later (a burst of changes makes one file). Only for an agent
    /// that lists `catalogue`: no other agent reads it.
    func scheduleCatalogue() {
        guard !frozenForRemoval, snapshot?.can("catalogue") == true else { return }
        catalogueGeneration += 1
        let generation = catalogueGeneration
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, generation == self.catalogueGeneration else { return }
            await self.writeCatalogue()
        }
        pending.append(task)
    }

    /// What of the agent's state and the window's settings the catalogue's requests depend on.
    func catalogueAgentStamp(_ state: AgentSnapshot, limit: Int) -> String {
        let known = OptionName.allCases.filter { state.knows($0) }.map(\.rawValue).joined(separator: ",")
        return "agent \((state.capabilities ?? []).sorted().joined(separator: ",")) \(limit) \(known) \(state.rateRange) \(String(describing: soundDefault))"
    }

    /// Builds `agent-catalog.json` from the saved playlists and the wallpapers shown last, each
    /// as the agent takes it in `set-playlist` and `set`, and writes it when it changed.
    ///
    /// The file is made only when what it is made from changed (`catalogueStamp` of the library,
    /// and what of the agent's state the requests depend on): a reload of the grid for a filter,
    /// an order, a page or a search costs a few database reads, not the resolution of every
    /// saved playlist.
    public func writeCatalogue() async {
        guard !frozenForRemoval, let state = snapshot, state.can("catalogue") else { return }
        let limit = state.can("playlist-modes") ? PlaylistOptions.maximumItemsRoundTwo : PlaylistOptions.maximumItems
        guard case .success(var libraryStamp) = await library.run({ try $0.catalogueStamp() }) else { return }
        // Round 3: the profiles go into the file for an agent that lists `profiles`.
        let withProfiles = state.can(RoundThreeCapability.profiles)
        if withProfiles, case .success(let profiles) = await library.run({ try $0.profilesStamp() }) { libraryStamp += "\n" + profiles }
        let stamp = catalogueAgentStamp(state, limit: limit) + "\n" + libraryStamp
        guard stamp != catalogueStampWritten else { return }
        catalogueBuilds += 1
        guard case .success(let source) = await library.run({ try $0.catalogueSource(itemLimit: limit) }) else { return }
        guard !frozenForRemoval else { return }
        let playlists: [(name: String, playlist: [String: Any])] = source.playlists.compactMap { resolved in
            let request = playlistRequest(resolved)
            // A saved playlist in a mode this agent does not play is not offered in its menu.
            guard !request.items.isEmpty, !(resolved.options.needsPlaylistModes && !state.can("playlist-modes")) else { return nil }
            return (resolved.name, request.jsonObject)
        }
        let recent: [(title: String, payload: [String: Any])] = source.recent.compactMap { subject in
            guard let folder = subject.folderPath else { return nil }
            let plan = ApplyPlan(subject: subject, kind: subject.kind, sound: soundDefault)
            var payload: [String: Any] = ["path": folder, "muted": plan.muted]
            if !plan.properties.isEmpty { payload["properties"] = plan.properties.mapValues(\.jsonObject) }
            if plan.allowNetwork { payload["allowNetwork"] = true }
            let options = plan.optionValues(for: state)
            if !options.isEmpty { payload["options"] = options.mapValues(\.jsonObject) }
            if let engine = plan.engineName(for: state), !engine.isEmpty { payload["engine"] = engine }
            return (subject.title, payload)
        }
        var profiles: [(name: String, profile: [String: Any])] = []
        if withProfiles {
            if !automation.loaded { await readAutomation() }
            for profile in automation.profiles.prefix(50) {
                // A profile whose wallpaper or playlist cannot be shown now is not listed for the
                // tray: the agent would leave that display empty. The window still loads it.
                let made = await agentProfile(profile, state: state)
                if made.complete { profiles.append((profile.name, made.profile)) }
            }
        }
        let data = CatalogueFile.encode(playlists: playlists, recent: recent, profiles: profiles)
        guard data != catalogueWritten else {
            catalogueStampWritten = stamp
            return
        }
        do {
            try CatalogueFile.write(data, to: paths.agentCatalogue)
            catalogueWritten = data
            catalogueStampWritten = stamp
        } catch let error as CatalogueWriteError {
            fail(Text.catalogueNotWritten(error.text))
        } catch {
            fail(Text.catalogueNotWritten("\(error)"))
        }
    }
}
