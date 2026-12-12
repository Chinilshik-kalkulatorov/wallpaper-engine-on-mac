import Foundation
import LibraryKit

// Increment 11, round 2: the window «Настройки» as Wallpaper Engine has it. Three tabs:
// «Производительность» (the playback lists and «Качество»), «Общее» and «О приложении». Every
// change is carried out at once (`set-rules`, the login switch); «Отмена» puts back the values
// the window opened with. A control exists only when the agent lists its capability.

/// What the window «Настройки» shows.
public struct SettingsWindowView: Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        public var value: String
        public var title: String
    }

    public enum Control: Equatable, Sendable {
        case choice([Choice])
        case toggle
        case slider(min: Double, max: Double, step: Double)
    }

    public struct Row: Equatable, Sendable, Identifiable {
        /// The rule's name, or `loginItem`, `audioRule`, `openSteamPage` for what is no rule of
        /// the playback lists.
        public var id: String
        public var setting: EngineSetting?
        public var label: String
        public var control: Control
        public var value: PropertyValue
        public var enabled: Bool
        /// Why the control is disabled; nil while it is enabled.
        public var reason: String?
        /// What the value means here, or a warning about it (a high frame rate, MSAA x8).
        public var note: String?
        public var noteIsWarning = false

        /// The same row as a declared property, for the control that draws it.
        public var description: PropertyDescription {
            switch control {
            case .choice(let choices):
                return PropertyDescription(name: id, type: "combo", label: label, settable: true, value: value,
                                           options: choices.map { .init(label: $0.title, value: .string($0.value)) })
            case .toggle:
                return PropertyDescription(name: id, type: "bool", label: label, settable: true, value: value)
            case .slider(let min, let max, let step):
                return PropertyDescription(name: id, type: "slider", label: label, settable: true, value: value, min: min, max: max, step: step,
                                           fraction: step < 1)
            }
        }
    }

    public struct Section: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var rows: [Row] = []
        /// Plain lines under the rows (a state, what a section means on this Mac).
        public var lines: [String] = []
        /// «Низкое / Среднее / Высокое / Ультра» stand above the rows.
        public var offersPresets = false
    }

    public static let loginItemID = "loginItem"
    public static let audioRuleID = "audioRule"
    public static let openSteamPageID = "openSteamPage"
    /// Round 3: «Обновлять автоматически» and «Выцветание при смене обоев».
    public static let automaticUpdatesID = "automaticUpdates"
    public static let fadeID = "fadeTransition"
    /// 1.1.1: «Возвращать кнопку «ЗАПУСТИТЬ» в Steam» and «Когда Steam убирает кнопку «ЗАПУСТИТЬ»».
    public static let steamRowKeepID = "steamRowKeep"
    public static let steamRowOnResetID = "steamRowOnReset"

    public var performance: [Section] = []
    public var general: [Section] = []
    /// «О приложении»: the version, what the program is, the licences, the state of the wallpapers.
    public var aboutLines: [String] = []
    /// Why the rules cannot be changed (no wallpapers running, an agent without rules); nil while they can.
    public var reason: String?
    /// «Реакция на звук»: its state and buttons (the same as the sheet «Правила» had).
    public var audio = AudioView(available: false, reason: nil)
    /// «Заставка»: one line about it.
    public var screensaverLine: String?
    public var steamLines: [String] = []
    /// 1.1.1: the keeper's service, from `driftglass-steamrow service status --json`.
    public var steamServiceLine = ""
    public var offersRestartSteam = false
    public var restartSteamEnabled = false
    public var canStopEngine = false
    public var canUninstall = false
    /// «Отмена» has something to put back.
    public var hasChanges = false
    /// Round 3: «Обновления Мастерской», and whether the buttons of the rules for applications
    /// and of the hot keys exist (the agent lists `app-rules`, `hotkeys`).
    public var updates: UpdatesView?
    public var offersAppRules = false
    public var offersHotkeys = false

    public init() {}

    public func row(_ id: String) -> Row? { (performance + general).flatMap(\.rows).first { $0.id == id } }
    public func section(_ id: String) -> Section? { (performance + general).first { $0.id == id } }
}

/// The values the window «Настройки» opened with: what «Отмена» goes back to.
public struct SettingsBaseline: Equatable, Sendable {
    public var rules: [String: PropertyValue] = [:]
    public var audioRule: String?
    public var loginItem = false
    public var openSteamPage = true
    /// 1.1.0: «Внешний вид».
    public var skin = WindowSkin.defaultChoice
    public var theme = "system"
    public var snowfall = true
    /// 1.1.1: the keeper's two settings.
    public var steamRowKeep = true
    public var steamRowOnReset = SteamRowSettings.OnReset.ask
}

extension AppModel {
    // MARK: - What the window shows

    private func settingsRow(_ setting: EngineSetting, rules: AgentRules, enabled: Bool, reason: String?) -> SettingsWindowView.Row {
        let playbackRules = snapshot?.can("playback-rules") ?? false
        let pausePicture = offersPausePicture
        let value = rules.value(of: setting) ?? setting.standard(pausePicture: pausePicture)
        let control: SettingsWindowView.Control
        switch setting.kind(playbackRules: playbackRules, pausePicture: pausePicture) {
        case .choice(let words):
            control = .choice(words.map { SettingsWindowView.Choice(value: $0, title: Text.settingChoice(setting, $0)) })
        case .flag:
            control = .toggle
        case .number(let range, let step):
            control = .slider(min: range.lowerBound, max: range.upperBound, step: step)
        }
        let reported = rules.value(of: setting) != nil
        var row = SettingsWindowView.Row(id: setting.rawValue, setting: setting, label: Text.settingLabel(setting), control: control, value: value,
                                         enabled: enabled && reported, reason: enabled ? (reported ? nil : Text.ruleNotReported) : reason)
        let note = Text.settingNote(setting, value)
        row.note = note?.text
        row.noteIsWarning = note?.isWarning ?? false
        return row
    }

    /// The settings a control exists for with this agent: `rules`, and the rule's own capability.
    func offeredSettings(_ names: [EngineSetting]) -> [EngineSetting] {
        guard let snapshot, snapshot.can("rules") else { return [] }
        return names.filter { setting in setting.capability.map { snapshot.can($0) } ?? true }
    }

    public var settingsWindowView: SettingsWindowView {
        var view = SettingsWindowView()
        let rules = snapshot?.rules ?? AgentRules()
        if snapshot == nil {
            view.reason = Text.rulesNeedAgent
        } else if snapshot?.can("rules") != true {
            view.reason = Text.rulesNotInAgent
        }
        let enabled = view.reason == nil && !isBusy
        func rows(_ names: [EngineSetting]) -> [SettingsWindowView.Row] {
            offeredSettings(names).map { settingsRow($0, rules: rules, enabled: enabled, reason: view.reason) }
        }
        // «Производительность».
        var playback = SettingsWindowView.Section(id: "playback", title: Text.settingsPlaybackHeading)
        playback.rows = rows([.whenFocused, .whenCovered, .whenFullscreen, .whenOtherAudio, .whenDisplayAsleep, .onBattery, .lowPowerMode])
        if let reason = view.reason { playback.lines.append(reason) }
        if snapshot?.can("playback-rules") == true { playback.lines.append(Text.settingsStopWhileOpen) }
        var quality = SettingsWindowView.Section(id: "quality", title: Text.settingsQualityHeading)
        quality.rows = rows([.fps, .msaa, .postprocessing, .textureResolution, .shadows, .volumetrics, .reflection, .sceneScale])
        quality.offersPresets = snapshot?.can("quality") == true && snapshot?.can("rules") == true
        if quality.offersPresets { quality.lines.append(Text.settingsQualityReloads) }
        view.performance = [playback, quality]

        // «Общее».
        var startup = SettingsWindowView.Section(id: "startup", title: Text.settingsStartupHeading)
        startup.rows.append(SettingsWindowView.Row(id: SettingsWindowView.loginItemID, setting: nil, label: Text.checkboxLogin, control: .toggle,
                                                   value: .bool(loginItemEnabled), enabled: !isBusy, reason: nil))
        startup.rows += rows([.safeMode])
        var sound = SettingsWindowView.Section(id: "sound", title: Text.settingsSoundHeading)
        sound.rows += rows([.audioOutput])
        let audio = audioView
        view.audio = audio
        if audio.available {
            sound.rows.append(SettingsWindowView.Row(id: SettingsWindowView.audioRuleID, setting: nil, label: Text.settingsAudioResponse, control: .toggle,
                                                     value: .bool(audio.ruleOn ?? false), enabled: enabled && audio.ruleOn != nil, reason: view.reason))
        }
        sound.rows += rows([.audioGain, .audioThreshold])
        var mouse = SettingsWindowView.Section(id: "mouse", title: Text.settingsMouseHeading)
        mouse.rows = rows([.clicks])
        var screensaver = SettingsWindowView.Section(id: "screensaver", title: Text.screensaverTitle)
        view.screensaverLine = snapshot?.can("screensaver") == true ? Text.settingsScreensaverLine(snapshot?.screensaver) : nil
        if let line = view.screensaverLine { screensaver.lines.append(line) }
        var steam = SettingsWindowView.Section(id: "steam", title: Text.settingsSteamHeading)
        view.steamLines = steamRowLines
        // 1.1.1: the service's state next to the row's.
        view.steamServiceLine = steamRowServiceLine
        steam.lines = view.steamLines + [view.steamServiceLine]
        steam.rows.append(SettingsWindowView.Row(id: SettingsWindowView.openSteamPageID, setting: nil, label: Text.settingsOpenSteamPage, control: .toggle,
                                                 value: .bool(windowState.openSteamPageOnSubscribe), enabled: true, reason: nil))
        // 1.1.1: the keeper's settings (`<support>/steamrow-settings.json`).
        var keeper = SettingsWindowView.Section(id: "steamRow", title: Text.settingsSteamRowHeading)
        keeper.rows.append(SettingsWindowView.Row(id: SettingsWindowView.steamRowKeepID, setting: nil, label: Text.checkboxSteamRowKeep, control: .toggle,
                                                  value: .bool(steamRowSettings.keep), enabled: !isBusy, reason: nil))
        keeper.rows.append(SettingsWindowView.Row(id: SettingsWindowView.steamRowOnResetID, setting: nil, label: Text.settingsSteamRowOnReset,
                                                  control: .choice(SteamRowSettings.OnReset.allCases.map {
                                                      SettingsWindowView.Choice(value: $0.rawValue, title: Text.steamRowOnResetTitle($0))
                                                  }),
                                                  value: .string(steamRowSettings.onReset.rawValue), enabled: !isBusy, reason: nil))
        keeper.lines.append(Text.settingsSteamRowNote)
        // Round 3: «Обновления Мастерской» (the client downloads; the window shows and imports)
        // and the rest of the window («Выцветание», the rules for applications, the hot keys,
        // the block list, «Сбросить настройки»: their buttons are the window's).
        var updatesSection = SettingsWindowView.Section(id: "updates", title: Text.updatesHeading)
        let updatesNow = updatesView
        updatesSection.rows.append(SettingsWindowView.Row(id: SettingsWindowView.automaticUpdatesID, setting: nil, label: Text.checkboxAutomaticUpdates,
                                                          control: .toggle, value: .bool(updatesNow.automatic), enabled: !isBusy, reason: nil))
        updatesSection.lines.append(updatesNow.lastCheck)
        if updatesNow.count > 0 || updatesNow.gone > 0 { updatesSection.lines.append(Text.updatesMarked(updatesNow.count, gone: updatesNow.gone)) }
        if let words = updatesNow.subscriptions { updatesSection.lines.append(words) }
        view.updates = updatesNow
        var more = SettingsWindowView.Section(id: "more", title: Text.settingsMoreHeading)
        if offersFade {
            more.rows.append(SettingsWindowView.Row(id: SettingsWindowView.fadeID, setting: nil, label: Text.checkboxFade, control: .toggle,
                                                    value: .bool(windowState.fadeTransition), enabled: true, reason: nil))
        }
        view.offersAppRules = snapshot?.can(RoundThreeCapability.appRules) == true
        view.offersHotkeys = snapshot?.can(RoundThreeCapability.hotkeys) == true
        // 1.1.0: «Внешний вид» (the skin, the appearance, the falling snow) comes first.
        view.general = [appearanceSection] + [startup, sound, screensaver, steam, keeper, updatesSection, more] + (mouse.rows.isEmpty ? [] : [mouse])
        if offersPausePicture { playback.lines.append(Text.settingsPausePictureLine) }
        view.performance[0] = playback
        let bar = steamBar
        view.offersRestartSteam = bar.button == .restartSteam || bar.busy
        view.restartSteamEnabled = bar.button == .restartSteam && !bar.busy && !isBusy

        // «О приложении».
        var engine = [agentLine]
        if let skipped = snapshot?.restoreSkipped, !skipped.isEmpty { engine.append(Text.agentRestoreSkipped(skipped)) }
        view.aboutLines = engine
        view.canStopEngine = !isBusy && ((jobStatus?.loaded ?? false) || snapshot != nil)
        view.canUninstall = uninstallTarget != nil
        if let baseline = settingsBaseline { view.hasChanges = baseline != currentBaseline() }
        return view
    }

    /// The values «Отмена» compares with.
    func currentBaseline() -> SettingsBaseline {
        var baseline = SettingsBaseline(audioRule: snapshot?.rules?.audio, loginItem: loginItemEnabled, openSteamPage: windowState.openSteamPageOnSubscribe,
                                        skin: windowState.skin, theme: windowState.theme, snowfall: windowState.snowfall,
                                        steamRowKeep: steamRowSettings.keep, steamRowOnReset: steamRowSettings.onReset)
        if let rules = snapshot?.rules {
            for setting in offeredSettings(EngineSetting.allCases) {
                if let value = rules.value(of: setting) { baseline.rules[setting.rawValue] = value }
            }
        }
        return baseline
    }

    // MARK: - Actions

    func executeAppSettings(_ action: Action) async {
        switch action {
        case .setEngineSetting(let setting, let value):
            await setEngineSetting(setting, value: value)
        case .applyQualityPreset(let preset):
            await applyQualityPreset(preset)
        case .settingsOpened:
            await refreshAgentState()
            // 1.1.1: the keeper's settings as the file holds them, and the service's state.
            loadSteamRowSettings()
            await refreshSteamRowService()
            settingsBaseline = currentBaseline()
            changed()
        case .settingsAccepted:
            settingsBaseline = nil
            changed()
        case .settingsCancelled:
            await cancelSettings()
        default:
            break
        }
    }

    /// One `set-rules` with these names; true when the agent took it.
    func sendRules(_ values: [String: PropertyValue], success: String) async -> Bool {
        guard !values.isEmpty else { return true }
        guard let snapshot else {
            fail(Text.agentNotRunningError)
            return false
        }
        guard snapshot.can("rules") else {
            fail(Text.rulesNotInAgent)
            return false
        }
        guard let change = try? AgentRequest.setRules(values) else {
            fail(Text.requestNotEncodable("set-rules"))
            return false
        }
        return conclude(await request(change), success: success)
    }

    func setEngineSetting(_ setting: EngineSetting, value: PropertyValue) async {
        await refreshAgentState()
        guard let snapshot else {
            fail(Text.agentNotRunningError)
            changed()
            return
        }
        // A control that exists only with a capability sends nothing to an agent without it.
        guard offeredSettings([setting]).contains(setting) else {
            fail(Text.settingNotInAgent(setting))
            changed()
            return
        }
        guard let accepted = setting.accepted(value, playbackRules: snapshot.can("playback-rules"), pausePicture: offersPausePicture) else {
            fail(Text.settingRefused(setting))
            changed()
            return
        }
        guard snapshot.rules?.value(of: setting) != accepted else { return }
        _ = await sendRules([setting.rawValue: accepted], success: Text.settingChanged(setting, accepted))
    }

    private func applyQualityPreset(_ preset: QualityPreset) async {
        await refreshAgentState()
        let offered = Set(offeredSettings(EngineSetting.allCases))
        var values: [String: PropertyValue] = [:]
        for entry in preset.values where offered.contains(entry.setting) { values[entry.setting.rawValue] = entry.value }
        guard !values.isEmpty else {
            fail(snapshot == nil ? Text.agentNotRunningError : Text.rulesNotInAgent)
            return
        }
        _ = await sendRules(values, success: Text.qualityPresetApplied(preset))
    }

    /// «Отмена» of «Настройки»: the rules, the login switch and the Steam switch go back to
    /// what they were when the window opened. What a sheet of its own changed (the screensaver,
    /// «Перезапустить Steam», the sound permission) is not taken back.
    private func cancelSettings() async {
        guard let baseline = settingsBaseline else { return }
        settingsBaseline = nil
        await refreshAgentState()
        let now = currentBaseline()
        var back: [String: PropertyValue] = [:]
        for (name, value) in baseline.rules where now.rules[name] != nil && now.rules[name] != value { back[name] = value }
        if let rule = baseline.audioRule, now.audioRule != nil, now.audioRule != rule { back["audio"] = .string(rule) }
        var restored = back.count
        var failed = false
        if !back.isEmpty { failed = !(await sendRules(back, success: "")) }
        if baseline.loginItem != loginItemEnabled {
            await execute(.setLoginItem(baseline.loginItem))
            restored += 1
        }
        if baseline.openSteamPage != windowState.openSteamPageOnSubscribe {
            windowState.openSteamPageOnSubscribe = baseline.openSteamPage
            saveWindowState()
            restored += 1
        }
        // 1.1.1: the keeper's settings (the service follows the switch again).
        if baseline.steamRowOnReset != steamRowSettings.onReset {
            await execute(.setSteamRowOnReset(baseline.steamRowOnReset.rawValue))
            restored += 1
        }
        if baseline.steamRowKeep != steamRowSettings.keep {
            await execute(.setSteamRowKeep(baseline.steamRowKeep))
            restored += 1
        }
        // 1.1.0: «Внешний вид».
        var lookChanged = false
        if baseline.skin != windowState.skin {
            windowState.skin = baseline.skin
            restored += 1
            lookChanged = true
        }
        if baseline.theme != windowState.theme {
            windowState.theme = baseline.theme
            restored += 1
            lookChanged = true
        }
        if baseline.snowfall != windowState.snowfall {
            windowState.snowfall = baseline.snowfall
            restored += 1
            lookChanged = true
        }
        if lookChanged {
            saveWindowState()
            onThemeChange?()
        }
        if !failed { say(restored > 0 ? Text.settingsRestored(restored) : Text.settingsNothingToRestore) }
        changed()
    }
}

extension AppModel.Action {
    /// The actions of the window «Настройки» (and the rules of the sheet of before): they run
    /// one after another, so that «Отмена» sees every change made before it pressed.
    var queuesWithSettings: Bool {
        switch self {
        case .setEngineSetting, .applyQualityPreset, .settingsOpened, .settingsCancelled, .settingsAccepted, .setLoginItem, .setOpenSteamPageOnSubscribe,
             .setRule, .setWindowSkin, .setSnowfall, .setTheme, .setSteamRowKeep, .setSteamRowOnReset:
            return true
        default:
            return false
        }
    }
}
