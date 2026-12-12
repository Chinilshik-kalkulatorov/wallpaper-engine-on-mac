import Foundation
import LibraryKit

// Increment 11, round 3: the first-run wizard (four pages, on a library this build made new only),
// «Установлено ▾ → Настроить заставку» with «Совпадает с обоями / Настраивается отдельно» (the
// agent takes a source per display), «Открыть фоновое изображение» (the agent's still-picture kind),
// file and folder properties of web wallpapers, «Сбросить настройки», and «Выцветание» for a
// change made in the window. Each control exists only when the agent lists its capability.

extension AppModel {
    func executeRoundThree(_ action: Action) async {
        switch action {
        case .wizardFinish(let choices):
            await finishWizard(choices)
        case .wizardSkip:
            await markWizardShown()
            say(Text.wizardSkipped)
        case .installedScreensaverMode(let on):
            guard screensaverMode != on else { return }
            screensaverMode = on
            if on { await refreshAgentState() }
            changed()
            if on { say(screensaverModeHint) }
        case .screensaverMatchesWallpaper(let match):
            await screensaverMatches(match)
        case .screensaverChoose(let key):
            await screensaverChoose(key)
        case .openPicture(let path):
            await openPicture(path)
        case .setFileProperty(let itemID, let name, let path):
            await setFileProperty(itemID: itemID, name: name, path: path)
        case .resetSettings:
            await resetSettings()
        case .setFadeTransition(let on):
            windowState.fadeTransition = on
            saveWindowState()
            changed()
            say(on ? Text.fadeOn : Text.fadeOff)
        case .setTheme(let theme):
            guard WindowState.themes.contains(theme) else { return }
            windowState.theme = theme
            saveWindowState()
            changed()
            onThemeChange?()
        default:
            break
        }
    }

    // MARK: - «Выцветание»

    /// The seconds of the fade a `set` of the window carries; nil without the capability or with
    /// the switch off.
    var windowFade: Double? {
        guard windowState.fadeTransition, snapshot?.can(RoundThreeCapability.setTransition) == true else { return nil }
        return AppModel.windowFadeSeconds
    }

    /// One second, the agent's default for a fade of `set`.
    nonisolated public static let windowFadeSeconds = 1.0

    /// Whether «Выцветание» is offered (the agent lists `set-transition`).
    public var offersFade: Bool { snapshot?.can(RoundThreeCapability.setTransition) == true }

    // MARK: - The first-run wizard

    /// Reads whether the wizard was shown: it is wanted only for a library this build made new.
    func readWizardState() async {
        guard case .success(let shown) = await library.run({ try $0.store().wizardShown() }) else { return }
        if wizardWanted != !shown {
            wizardWanted = !shown
            changed()
        }
    }

    private func markWizardShown() async {
        wizardWanted = false
        changed()
        if case .failure(let failure) = await library.run({ try $0.store().setWizardShown(true) }) {
            fail(Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    /// «Готово»: what the pages chose is carried out, and the wizard is not shown again.
    private func finishWizard(_ choices: WizardChoices) async {
        await refreshAgentState()
        var done: [String] = []
        if let quality = choices.quality, offeredSettings(EngineSetting.allCases).contains(.msaa) || offeredSettings(EngineSetting.allCases).contains(.fps) {
            await executeAppSettings(.applyQualityPreset(quality))
            done.append(Text.wizardQualityDone(quality))
        }
        if choices.startAtLogin != loginItemEnabled {
            await execute(.setLoginItem(choices.startAtLogin))
        }
        done.append(choices.startAtLogin ? Text.wizardLoginOn : Text.wizardLoginOff)
        if snapshot?.can("audio") == true {
            let wanted = PropertyValue.string(choices.audioResponse ? "on" : "off")
            if snapshot?.rules?.audio.map({ PropertyValue.string($0) }) != wanted { await setRule(.audio, value: wanted) }
            done.append(choices.audioResponse ? Text.wizardAudioOn : Text.wizardAudioOff)
        }
        if WindowState.themes.contains(choices.theme), choices.theme != windowState.theme {
            windowState.theme = choices.theme
            saveWindowState()
            onThemeChange?()
        }
        await markWizardShown()
        say(Text.wizardFinished(done))
    }

    /// Called when the window's theme changes (the window sets its appearance).
    public var themeAppearance: String { windowState.theme }

    // MARK: - «Установлено ▾ → Настроить заставку»

    /// «Настраивается отдельно»: the agent's screensaver shows a wallpaper of its own (the common
    /// source or a display's), or he chose that mode in the window (kept in window-state.json
    /// until he clicks a tile). Without an agent only the window's choice is known.
    var screensaverSeparate: Bool {
        if windowState.screensaverSeparate { return true }
        guard let status = snapshot?.screensaver else { return false }
        if case .item? = status.source { return true }
        return status.displays.values.contains { if case .item = $0 { return true } else { return false } }
    }

    /// What the grid shows while it chooses the screensaver.
    public var screensaverGridView: ScreensaverGridView {
        let state = snapshot
        let status = state?.screensaver
        let offered = state?.can("screensaver") == true
        let perDisplay = state?.can(RoundThreeCapability.screensaverDisplays) == true
        let separate = screensaverSeparate
        var chosen: Set<String> = []
        func key(of path: String) -> String? { items.first { $0.folderPath == path }?.id ?? wallpaperChoices.first { $0.folderPath == path }?.id }
        if case .item(let path)? = status?.source, let found = key(of: path) { chosen.insert(found) }
        let target = targetDisplay.flatMap { id in displays.first { $0.id == id } }
        if let uuid = target?.uuid, case .item(let path)? = status?.displays[uuid], let found = key(of: path) { chosen = [found] }
        return ScreensaverGridView(active: screensaverMode, offered: offered, matchesWallpaper: !separate, perDisplay: perDisplay && displays.count > 1,
                                   chosenKeys: chosen, hint: screensaverModeHint)
    }

    private var screensaverModeHint: String {
        guard let state = snapshot else { return Text.screensaverNeedsAgent }
        guard state.can("screensaver") else { return Text.screensaverNotInAgent }
        if !screensaverSeparate { return Text.screensaverMatchesHint }
        if state.can(RoundThreeCapability.screensaverDisplays), displays.count > 1 {
            let name = targetDisplay.flatMap { id in displays.first { $0.id == id } }.map(DisplayPresentation.name)
            return Text.screensaverSeparateHint(display: name)
        }
        return Text.screensaverSeparateHint(display: nil)
    }

    private func screensaverMatches(_ match: Bool) async {
        windowState.screensaverSeparate = !match
        saveWindowState()
        changed()
        guard match else {
            say(screensaverModeHint)
            return
        }
        await refreshAgentState()
        guard let state = snapshot, state.can("screensaver") else {
            say(Text.screensaverMatchesHint)
            return
        }
        // Every display shows its own wallpaper again: the common source back to «current», and
        // the displays' own sources taken away.
        var fields: [String: Any] = ["source": "current"]
        if state.can(RoundThreeCapability.screensaverDisplays), let own = state.screensaver?.displays, !own.isEmpty {
            fields["displays"] = Dictionary(uniqueKeysWithValues: own.keys.map { ($0, NSNull() as Any) })
        }
        guard let change = try? AgentRequest.setScreensaver(fields) else { return }
        _ = conclude(await request(change), success: Text.screensaverShowsCurrent)
    }

    /// A tile clicked while the grid chooses the screensaver.
    private func screensaverChoose(_ key: String) async {
        guard screensaverSeparate else {
            fail(Text.screensaverMatchesHint)
            return
        }
        await refreshAgentState()
        guard let state = snapshot else {
            fail(Text.screensaverNeedsAgent)
            return
        }
        if state.can(RoundThreeCapability.screensaverDisplays), displays.count > 1, let target = targetDisplay,
           let uuid = displays.first(where: { $0.id == target })?.uuid {
            await setScreensaver(.displaySource(uuid: uuid, itemID: key, follow: false))
        } else {
            await setScreensaver(.source(itemID: key))
        }
    }

    // MARK: - «Открыть фоновое изображение»

    /// The picture is copied into the application's folder (it stays when the original moves)
    /// and shown on the target display as the agent's still-picture kind.
    private func openPicture(_ path: String) async {
        let source = URL(fileURLWithPath: path)
        guard AppModel.pictureExtensions.contains(source.pathExtension.lowercased()) else {
            fail(Text.pictureNotAPicture(source.lastPathComponent))
            return
        }
        await refreshAgentState()
        guard let state = snapshot else {
            fail(Text.agentNotRunningError)
            return
        }
        guard state.can(RoundThreeCapability.image) else {
            fail(Text.pictureNotInAgent)
            return
        }
        let directory = picturesDirectory
        let copied: URL
        var reused = false
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let earlier = AppModel.pictureCopy(of: source, in: directory) {
                // The same picture opened again: its earlier copy is shown, nothing is copied.
                copied = earlier
                reused = true
            } else {
                copied = directory.appendingPathComponent(String(UUID().uuidString.prefix(8)) + "-" + DisplayText.clean(source.lastPathComponent, limit: 120)
                    .replacingOccurrences(of: "/", with: "_"))
                // A clone where the volume allows it; a copy otherwise.
                if copyfile(source.path, copied.path, nil, copyfile_flags_t(COPYFILE_CLONE | COPYFILE_EXCL)) != 0 {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: copied.path])
                }
            }
        } catch {
            fail(Text.pictureNotCopied(source.lastPathComponent, "\(error.localizedDescription)"))
            return
        }
        let display = targetDisplay
        guard let change = try? AgentRequest.set(path: copied.path, display: display, muted: true, properties: [:], allowNetwork: false, options: [:],
                                                 engine: nil, fade: windowFade) else {
            fail(Text.requestNotEncodable("set"))
            return
        }
        let shown = conclude(await request(change), success: Text.pictureShown(source.lastPathComponent, displayName(display)))
        if !shown, !reused { try? FileManager.default.removeItem(at: copied) }
        if shown { prunePictureCopies(keeping: copied) }
    }

    /// An earlier copy in the pictures folder with the same bytes as `source`, if there is one.
    nonisolated static func pictureCopy(of source: URL, in directory: URL) -> URL? {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let size = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              let names = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        let candidates = names.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isRegularFile == true && values.fileSize == size
        }
        guard !candidates.isEmpty, let wanted = try? Data(contentsOf: source, options: .mappedIfSafe) else { return nil }
        return candidates.sorted { $0.lastPathComponent < $1.lastPathComponent }.first { (try? Data(contentsOf: $0, options: .mappedIfSafe)) == wanted }
    }

    /// Removes the copies of pictures that nothing shows any more: no display, and not the
    /// screensaver. Only where the agent's state names everything it keeps: the layout
    /// `separate`, no application rule holding (it keeps what it put aside), no snapshot held.
    /// A display that is not connected keeps its saved wallpaper unseen; a copy it named is
    /// opened again by the owner if it went.
    func prunePictureCopies(keeping: URL) {
        guard let state = snapshot, (state.layout ?? "separate") == "separate", state.activeAppRule == nil, state.heldSnapshot == nil else { return }
        func normal(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path }
        var used = Set(state.displays.compactMap { $0.wallpaper?.source }.map(normal))
        if case .item(let path)? = state.screensaver?.source { used.insert(normal(path)) }
        for source in (state.screensaver?.displays ?? [:]).values {
            if case .item(let path) = source { used.insert(normal(path)) }
        }
        used.insert(normal(keeping.path))
        guard let names = try? FileManager.default.contentsOfDirectory(at: picturesDirectory, includingPropertiesForKeys: [.isRegularFileKey],
                                                                       options: [.skipsHiddenFiles]) else { return }
        for url in names where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true && !used.contains(normal(url.path)) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The file extensions of the agent's still-picture kind.
    nonisolated public static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif"]

    /// «Открыть фоновое изображение» is offered (the agent lists `image`).
    public var offersPicture: Bool { snapshot?.can(RoundThreeCapability.image) == true }

    // MARK: - File and folder properties of web wallpapers

    /// A `file` or `directory` property of a web wallpaper takes a file or folder of this Mac (the
    /// agent serves it read-only to the page); nil clears it.
    private func setFileProperty(itemID: String, name: String, path: String?) async {
        await refreshAgentState()
        guard let state = snapshot, state.can(RoundThreeCapability.webUserFiles) else {
            fail(Text.filePropertiesNotInAgent)
            return
        }
        guard let subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        guard subject.shownKind == .web else {
            fail(Text.filePropertiesOnlyWeb)
            return
        }
        let showing = displaysShowing(folder: subject.folderPath)
        let reported = showing.first?.wallpaper?.properties ?? []
        let declared = reported.isEmpty ? (subject.declaration?.properties ?? []) : reported
        guard let property = declared.first(where: { $0.name == name }), property.type == "file" || property.type == "directory" else {
            fail(Text.propertyUnknown(name))
            return
        }
        let folder = property.type == "directory"
        var value = ""
        if let path {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue == folder,
                  FileManager.default.isReadableFile(atPath: path) else {
                fail(Text.filePropertyWrongKind(property.label, folder: folder))
                return
            }
            value = URL(fileURLWithPath: path).standardizedFileURL.path
        }
        let chosen = value
        let saved = await library.run { try $0.changeSettings(key: itemID) { settings in
            if chosen.isEmpty { settings.properties[name] = nil } else { settings.properties[name] = .string(chosen) }
        } }
        if case .failure(let failure) = saved {
            fail(Text.settingsNotSaved(Text.failure(failure)))
            return
        }
        var refusal: String?
        for display in showing {
            guard let change = try? AgentRequest.setProperties([name: .string(value)], display: display.id) else { continue }
            switch await request(change) {
            case .success(let reply):
                if let state = reply.state { agent = .running(state) }
                if !reply.ok { refusal = refusalText(reply) }
            case .failure(let error):
                refusal = error.description
            }
        }
        await refreshPanel(itemID)
        if let refusal {
            fail(Text.filePropertyRefused(property.label, refusal))
        } else {
            say(value.isEmpty ? Text.filePropertyCleared(property.label) : Text.filePropertyChosen(property.label, URL(fileURLWithPath: value).lastPathComponent))
        }
    }

    // MARK: - «Сбросить настройки»

    /// Every setting of «Настройки» back to Wallpaper Engine's default: the rules the agent takes,
    /// sound response on, «Обновлять автоматически» on, «Открывать страницу в Steam при подписке»
    /// on, «Выцветание» on. The library, the playlists, the rules for applications, the hot keys
    /// and the profiles stay.
    private func resetSettings() async {
        await refreshAgentState()
        var values: [String: PropertyValue] = [:]
        if let state = snapshot {
            let pausePicture = offersPausePicture
            for setting in offeredSettings(EngineSetting.allCases) where state.rules?.value(of: setting) != setting.standard(pausePicture: pausePicture) {
                values[setting.rawValue] = setting.standard(pausePicture: pausePicture)
            }
            if state.can("audio"), state.rules?.audio != "on" { values[AgentRules.Name.audio.rawValue] = .string("on") }
        }
        var failed = false
        if !values.isEmpty { failed = !(await sendRules(values, success: "")) }
        // The window's own settings count too.
        var count = values.count
        if !windowState.openSteamPageOnSubscribe { count += 1 }
        if !windowState.fadeTransition { count += 1 }
        windowState.openSteamPageOnSubscribe = true
        windowState.fadeTransition = true
        saveWindowState()
        if !updates.automatic, case .success = await library.run({ try $0.setAutomaticUpdates(true) }) {
            updates.automatic = true
            count += 1
        }
        if !failed { say(Text.settingsReset(count)) }
        changed()
    }
}

/// The grid of «Установлено» while it chooses the screensaver.
public struct ScreensaverGridView: Sendable, Equatable {
    public var active: Bool
    /// The agent has a screensaver.
    public var offered: Bool
    /// «Совпадает с обоями» (true) / «Настраивается отдельно».
    public var matchesWallpaper: Bool
    /// A display may have a source of its own (`screensaver-displays`, several displays).
    public var perDisplay: Bool
    /// The tiles the screensaver shows now (of the target display, or the common source).
    public var chosenKeys: Set<String>
    public var hint: String
}
