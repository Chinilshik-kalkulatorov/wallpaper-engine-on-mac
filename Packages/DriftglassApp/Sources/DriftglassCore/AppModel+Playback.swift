import Foundation
import LibraryKit

// Playback options of one wallpaper (loudness, rate, scaling with the colour of the bars, flip,
// frame-rate limit), the scene engine of a scene, and the rules of the agent: the app side of the
// increment 4 contract. Nothing here is used with an agent that does not list the capability
// (`options`, `scene-engines`, `rules`): the control is then disabled and says why.

/// The playback part of the settings panel.
public struct PlaybackView: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var name: OptionName
        /// The value in force where the wallpaper shows, otherwise what is saved, otherwise the default.
        public var value: PropertyValue
        public var enabled: Bool
        /// Why the control is disabled; nil while it is enabled.
        public var reason: String?
        /// A change starts the wallpaper over (the renderer cannot take it while it runs).
        public var reloads: Bool
        /// The values the control offers when they are not the contract's range: the rate offers
        /// Wallpaper Engine's 10 to 200 %, narrowed further by a scene's engine; nil for the
        /// contract's range.
        public var range: ClosedRange<Double>?
        /// False where the control would do nothing (increment 6: "absent where it would do
        /// nothing"): the renderer does not take the option, the agent does not know its name,
        /// the scene offers no parallax, no colour table is in the base files, no filter is
        /// chosen (its strength), the colour settings are off (the four sliders). The panel
        /// hides such a row; `enabled` and `reason` still say why.
        public var present: Bool
        /// The choices of a menu that are not fixed (the colour tables of «Фильтр изображений»).
        public var choices: [PropertyDescription.Option]?

        public init(name: OptionName, value: PropertyValue, enabled: Bool, reason: String? = nil, reloads: Bool = false,
                    range: ClosedRange<Double>? = nil, present: Bool = true, choices: [PropertyDescription.Option]? = nil) {
            self.name = name
            self.value = value
            self.enabled = enabled
            self.reason = reason
            self.reloads = reloads
            self.range = range
            self.present = present
            self.choices = choices
        }
    }

    /// One row per option, in the order of `OptionName.allCases`.
    public var rows: [Row] = []
    /// The rows the panel shows, in the order of the Windows version.
    public var presentRows: [Row] { rows.filter(\.present) }
    /// The owner saved an option of «Звук и воспроизведение» (loudness, frame-rate limit) for
    /// this wallpaper, and it can be taken back now (the «Сбросить» of that heading).
    public var canReset = false
    /// The same for the options under «Свойства» (the «Сбросить» of that heading, together with
    /// the wallpaper's own properties).
    public var canResetPropertyOptions = false
    /// Every reason a control is disabled, each once, and which changes start the wallpaper over.
    public var notes: [String] = []
    /// The engine choice; nil for anything but a scene.
    public var engine: EngineView?

    public init() {}

    public func row(_ name: OptionName) -> Row? { rows.first { $0.name == name } }
}

/// The engine choice of a scene.
public struct EngineView: Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        /// nil is "auto".
        public var name: String?
        public var title: String
        /// False for an engine whose host is not installed, or that the agent does not know.
        public var available: Bool

        public init(name: String?, title: String, available: Bool) {
            self.name = name
            self.title = title
            self.available = available
        }
    }

    public var choices: [Choice]
    /// The engine the owner asked for; nil is "auto".
    public var selected: String?
    public var enabled: Bool
    public var reason: String?
    /// Which engine draws the scene now and what the engines tried before it reported.
    public var status: String?
    /// Set when the scene loaded and draws one flat colour: the sentence that says so and
    /// what to do (choose the other engine). Shown above `status`, as a warning.
    public var blank: String?
}

/// The rules sheet.
public struct RulesView: Equatable, Sendable {
    /// What the agent reports; a rule it does not report is nil and its control is disabled.
    public var rules: AgentRules
    public var enabled: Bool
    /// Why nothing can be changed; nil while the rules can be changed.
    public var reason: String?
    /// Rules that cannot be changed while the others can, each with its reason: a rule whose own
    /// capability the agent does not list (`clicks`). Such a rule has no value in `rules`, also
    /// when the agent reports one.
    public var blocked: [AgentRules.Name: String] = [:]

    /// Why the control of this rule is disabled; nil while it can be changed. In this order:
    /// nothing can be changed at all, the agent lacks what this rule needs, the agent did not
    /// report the rule.
    public func reason(for name: AgentRules.Name) -> String? {
        if !enabled { return reason }
        if let own = blocked[name] { return own }
        return rules[name] == nil ? Text.ruleNotReported : nil
    }
}

extension AppModel {
    // MARK: - What the panel shows

    /// Why no playback option of this wallpaper can be changed now; nil when they can.
    private func optionsBlocked(subject: SettingsSubject) -> String? {
        if subject.folderPath == nil { return Text.settingsNotDownloaded }
        guard let snapshot else { return Text.optionsNeedAgent }
        return snapshot.can("options") ? nil : Text.optionsNotInAgent
    }

    func playbackView(subject: SettingsSubject, kind: ItemKind, showing: [DisplayInfo]) -> PlaybackView {
        var view = PlaybackView()
        let shown = showing.first?.wallpaper
        let frameRate = snapshot?.rules?.fps ?? OptionValues.defaultFrameRate
        // In force on the display, else what is saved, else the default of the contract.
        // Round 2: between the two, the defaults «Применить ко всем» stored.
        let values = (shown?.options ?? OptionValues()).filled(from: subject.saved.options).filled(from: subject.defaults)
            .filled(from: .defaults(frameRate: frameRate, volume: soundDefault.volume))
        let roundTwo = snapshot?.knows(.zoom) ?? false
        let blocked = optionsBlocked(subject: subject)
        let scaling = values.scaling ?? "fill"
        let tables = subject.colourTables
        var notOffered: [OptionName] = []
        for name in OptionName.allCases {
            var row = PlaybackView.Row(name: name, value: values[name] ?? .bool(false), enabled: blocked == nil, reason: blocked)
            // Increment 6: an option the agent does not know is absent, whatever else holds.
            if !name.isLegacy {
                let knows: Bool
                if let shown, blocked == nil {
                    knows = shown.optionSupport[name] != nil || shown.options?[name] != nil
                } else {
                    knows = blocked == nil && (snapshot?.knows(name) ?? false)
                }
                if !knows { row.present = false }
            }
            if blocked == nil {
                // What the agent reports for the wallpaper that shows; for one that does not show,
                // what the agent never takes for its kind (no display reports anything then).
                var support = shown?.optionSupport[name]
                if shown == nil, OptionSupport.knownNone(name, kind: kind) { support = OptionSupport.none }
                switch support {
                case OptionSupport.none?:
                    row.enabled = false
                    row.reason = Text.optionNotTaken(name, kind: kind)
                    // «Сила фильтра» goes with «Фильтр изображений»: named once.
                    // The sliders that go with «Выравнивание» are not named either (round 2).
                    if row.present, name != .filterStrength, name != .position, !OptionName.freePlacement.contains(name) { notOffered.append(name) }
                    row.present = false
                case .reload?:
                    row.reloads = true
                default:
                    break
                }
                // The colour of the bars shows only where there are bars.
                if name == .background, row.enabled, scaling != "fit", scaling != "center" {
                    row.enabled = false
                    row.reason = Text.backgroundNeedsBars
                }
                // The rate: Wallpaper Engine's 10 to 200 %, and the engine of a scene may play
                // only part of it.
                if name == .rate, row.enabled {
                    // An agent of before increment 6 takes 25 % and more.
                    let agentRange = snapshot?.rateRange ?? OptionValues.rateRange
                    var range = max(OptionValues.panelRateRange.lowerBound, agentRange.lowerBound)...min(OptionValues.panelRateRange.upperBound, agentRange.upperBound)
                    if let limits = rateLimits(showing) {
                        let low = max(range.lowerBound, limits.lowerBound), high = min(range.upperBound, limits.upperBound)
                        if low < high { range = low...high }
                    }
                    row.range = range
                }
            }
            // What the wallpaper itself offers.
            switch name {
            case .parallax:
                // Only a scene whose camera follows the pointer (`SceneTraits`).
                if kind != .scene || subject.sceneTraits?.offersParallax != true { row.present = false }
            case .audio:
                // «Запись звука»: only for a wallpaper that declares that it reads the sound.
                let reads = subject.declaresAudio || subject.readsAudioByFiles || showing.contains { $0.wallpaper?.readsAudio == true }
                if !reads { row.present = false }
            case .position:
                // «Позиция»: along the axis on which a filled or fitted picture does not match the display.
                if scaling != "fill", scaling != "fit" { row.present = false }
            case .panX, .panY, .zoom:
                // «Горизонтально», «Вертикально», «Увеличить»: the alignment «Свободный».
                if scaling != "free" { row.present = false }
            case .scaling:
                // An agent of before round 2 has no «Свободный».
                if !roundTwo {
                    var offered = OptionValues.legacyScalings
                    if !offered.contains(scaling) { offered.append(scaling) }
                    row.choices = OptionValues.scalings.filter(offered.contains).map { PropertyDescription.Option(label: Text.scalingName($0), value: .string($0)) }
                }
            case .volume:
                // «Вывод звука» of «Настройки» is off: every wallpaper is silent whatever its slider says.
                if row.enabled, case .bool(false)? = snapshot?.rules?.value(of: .audioOutput) {
                    row.enabled = false
                    row.reason = Text.volumeOffInSettings
                }
            case .filter:
                if tables.isEmpty { row.present = false }
                // Wallpaper Engine's 25 entries first, numbered and in its order and words; then
                // the other tables of the base files by name.
                row.choices = AppModel.filterChoices(tables)
                // A saved table that the base files no longer hold is still shown, and named so.
                if case .string(let stem) = row.value, !stem.isEmpty, !tables.contains(where: { $0.stem == stem }) {
                    row.choices?.append(PropertyDescription.Option(label: Text.filterMissing(stem), value: .string(stem)))
                }
            default:
                break
            }
            view.rows.append(row)
        }
        // «Сила фильтра» while a table is chosen; the four sliders while «Показать настройки цвета» is on.
        let filterShown = view.row(.filter)?.present == true
        let colourShown = view.row(.color)?.present == true
        for index in view.rows.indices {
            switch view.rows[index].name {
            case .filterStrength:
                if !filterShown || values.filter.map({ $0.isEmpty }) ?? true { view.rows[index].present = false }
            case .brightness, .contrast, .saturation, .hue:
                if !colourShown || values.color != true { view.rows[index].present = false }
            default:
                break
            }
        }
        func resettable(_ names: [OptionName]) -> Bool {
            let explicit = showing.contains { display in names.contains { setExplicitly($0, on: display.wallpaper, saved: subject.saved.options) } }
            return blocked == nil && (!subject.saved.options.keeping(names).isEmpty || explicit)
        }
        view.canReset = resettable(OptionName.playbackSection)
        view.canResetPropertyOptions = resettable(OptionName.propertySection)
        var notes: [String] = []
        // Why a present control is disabled, and what is not offered for this kind of wallpaper.
        for reason in view.rows.filter(\.present).compactMap(\.reason) where !notes.contains(reason) { notes.append(reason) }
        if !notOffered.isEmpty { notes.append(Text.optionsNotOffered(notOffered, kind: kind)) }
        let reloading = view.rows.filter { $0.present && $0.enabled && $0.reloads }.map(\.name)
        if !reloading.isEmpty { notes.append(Text.optionsReload(reloading)) }
        if let range = view.row(.rate)?.range, view.row(.rate)?.present == true, range != OptionValues.panelRateRange {
            notes.append(Text.rateLimited(range, engine: shown?.scene?.engine))
        }
        // What the agent says about this wallpaper in its own words: above all that it loaded it
        // again on its own account (an option that needs it, a rebuild, another engine).
        // The note about a blank picture is not among them while the panel says the same in
        // Russian (`engine.blank`): once in the owner's language is enough.
        if let shown {
            let saidInWords = kind == .scene && shown.scene?.isBlank == true
            let own = shown.notes.filter { !(saidInWords && Text.isBlankPictureNote($0)) }
            if !own.isEmpty { notes.append(Text.rendererNotes(own)) }
        }
        view.notes = notes
        if kind == .scene { view.engine = engineView(subject: subject, shown: shown) }
        return view
    }

    /// The choices of «Фильтр изображений»: «Нет», Wallpaper Engine's 25 entries that the base
    /// files hold, numbered and in its order and words, then the other tables by name.
    nonisolated static func filterChoices(_ tables: [ColourTable]) -> [PropertyDescription.Option] {
        let numbered = WEImageFilters.numbered.filter { entry in tables.contains { $0.stem == entry.stem } }
        let others = tables.filter { table in !numbered.contains { $0.stem == table.stem } }
        return [PropertyDescription.Option(label: Text.filterNone, value: .string(""))]
            + numbered.map { PropertyDescription.Option(label: Text.filterNumbered($0.number, $0.russianName), value: .string($0.stem)) }
            + others.map { PropertyDescription.Option(label: $0.name, value: .string($0.stem)) }
    }

    /// The rates every display that shows the wallpaper can play (the narrowest of their engines).
    func rateLimits(_ showing: [DisplayInfo]) -> ClosedRange<Double>? {
        var result: ClosedRange<Double>?
        for display in showing {
            guard let limits = display.wallpaper?.scene?.rateLimits else { continue }
            guard let known = result else {
                result = limits
                continue
            }
            let low = max(known.lowerBound, limits.lowerBound), high = min(known.upperBound, limits.upperBound)
            result = low < high ? low...high : known
        }
        return result
    }

    private func engineView(subject: SettingsSubject, shown: WallpaperInfo?) -> EngineView {
        let engines = snapshot?.sceneEngines ?? []
        var choices = [EngineView.Choice(name: nil, title: Text.engineAuto, available: true)]
        choices += engines.map { EngineView.Choice(name: $0.name, title: Text.engineChoice($0.name, available: $0.available), available: $0.available) }
        let saved = subject.saved.engine
        if let saved, !engines.contains(where: { $0.name == saved }) {
            // Kept in the list so that the choice that is saved can be seen (and changed).
            choices.append(EngineView.Choice(name: saved, title: Text.engineUnknownChoice(saved), available: false))
        }
        var reason: String?
        if subject.folderPath == nil {
            reason = Text.settingsNotDownloaded
        } else if let snapshot {
            if !snapshot.can("scene-engines") { reason = Text.enginesNotInAgent }
        } else {
            reason = Text.enginesNeedAgent
        }
        var view = EngineView(choices: choices, selected: saved, enabled: reason == nil, reason: reason,
                              status: shown?.scene.map { Text.engineStatus($0) })
        if let scene = shown?.scene, scene.isBlank {
            let others = engines.filter { $0.available && $0.name != scene.engine }.map(\.name)
            let trying = shown?.notes.contains { $0.contains("another engine is being tried") } ?? false
            // What the agent says was asked for; the library's saved choice when it says nothing.
            let requested: String? = shown?.engineRequest.map { $0 == "auto" ? nil : $0 } ?? saved
            view.blank = Text.sceneBlankHint(scene, requested: requested, others: others, trying: trying)
        }
        return view
    }

    /// What the rules sheet shows.
    public var rulesView: RulesView {
        guard let snapshot else { return RulesView(rules: AgentRules(), enabled: false, reason: Text.rulesNeedAgent) }
        guard snapshot.can("rules") else { return RulesView(rules: snapshot.rules ?? AgentRules(), enabled: false, reason: Text.rulesNotInAgent) }
        var view = RulesView(rules: snapshot.rules ?? AgentRules(), enabled: true, reason: nil)
        // A rule with a capability of its own is used only when the agent lists that too.
        for name in AgentRules.Name.allCases {
            guard let capability = name.capability, !snapshot.can(capability) else { continue }
            view.blocked[name] = Text.ruleNotInAgent(name)
            // A value such an agent still reports (saved rules that outlived the feature) says
            // nothing: the control keeps its off default instead of showing a switch that is on.
            view.rules.clear(name)
        }
        return view
    }

    /// Whether an option is set on a display by somebody's choice. The loudness the window names
    /// itself for a wallpaper without a saved one (`SoundDefault`, rule 8) is the default, not a
    /// choice: there is nothing to take back then.
    func setExplicitly(_ name: OptionName, on wallpaper: WallpaperInfo?, saved: OptionValues) -> Bool {
        guard let wallpaper, wallpaper.optionsSet?.contains(name) == true else { return false }
        if name == .volume, saved.volume == nil, let wanted = soundDefault.requestVolume, let volume = wallpaper.options?.volume,
           abs(volume - wanted) < 0.005 { return false }
        return true
    }

    // MARK: - Options

    /// Changes one playback option of a wallpaper. On every display that shows it the option is
    /// changed at once (`set-options`); then it is saved, so it travels with the next `set`. A
    /// value the option does not take, or an option the renderer does not take, changes nothing.
    func setOption(itemID: String, name: OptionName, value: PropertyValue) async {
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
        if let blocked = optionsBlocked(subject: subject) {
            fail(blocked)
            await refreshPanel(itemID)
            return
        }
        guard let accepted = OptionValues.accepted(name, value) else {
            fail(Text.optionRefused(name))
            await refreshPanel(itemID)
            return
        }
        let showing = displaysShowing(folder: subject.folderPath)
        // Increment 6: a name the agent does not know is never sent (an agent of before would
        // refuse the whole request), and an option the wallpaper itself does not offer neither.
        let reporting = showing.compactMap(\.wallpaper).filter { $0.options != nil || !$0.optionSupport.isEmpty }
        if !name.isLegacy, snapshot?.knows(name) != true || reporting.contains(where: { $0.optionSupport[name] == nil && $0.options?[name] == nil }) {
            fail(Text.optionNotInAgent(name))
            await refreshPanel(itemID)
            return
        }
        if name == .parallax, subject.sceneTraits?.offersParallax != true {
            fail(Text.parallaxNotOffered)
            await refreshPanel(itemID)
            return
        }
        // Refused as the panel shows it: where the wallpaper shows, by what the agent reports;
        // where it does not, by what the agent never takes for its kind (saved, it would be
        // ignored, and «применится, когда обои будут показаны» would not be true).
        if showing.contains(where: { $0.wallpaper?.optionSupport[name] == OptionSupport.none })
            || (showing.isEmpty && OptionSupport.knownNone(name, kind: subject.shownKind)) {
            let kind = showing.first?.wallpaper.map { ItemKind(name: $0.kind) } ?? subject.shownKind
            fail(Text.optionNotTaken(name, kind: kind))
            await refreshPanel(itemID)
            return
        }
        // An agent of before increment 6 takes 25 % and more, and would refuse the rest.
        if name == .rate, case .number(let rate) = accepted, let range = snapshot?.rateRange, !range.contains(rate) {
            fail(Text.rateOutsideAgent(range))
            await refreshPanel(itemID)
            return
        }
        // The engine of a scene says which rates it plays; the agent refuses the others.
        if name == .rate, case .number(let rate) = accepted, let limits = rateLimits(showing), !limits.contains(rate) {
            fail(Text.rateOutsideEngine(limits, engine: showing.first?.wallpaper?.scene?.engine))
            await refreshPanel(itemID)
            return
        }
        var reloaded = false
        for display in showing {
            guard let change = try? AgentRequest.setOptions([name.rawValue: accepted], display: display.id) else {
                fail(Text.optionRefused(name))
                return
            }
            let result = await request(change)
            guard case .success(let reply) = result, reply.ok else {
                // Refused or unreachable: nothing is saved, and the panel shows the value in force.
                _ = conclude(result, success: "")
                await refreshPanel(itemID)
                return
            }
            if let state = reply.state { agent = .running(state) }
            if display.wallpaper?.optionSupport[name] == .reload { reloaded = true }
        }
        let saved = await library.run { try $0.changeSettings(key: itemID) { $0.options[name] = accepted } }
        markPlaylists(holding: itemID)
        await refreshPanel(itemID)
        let text = Text.optionApplied(name, Text.optionValue(name, accepted), displays: showing.count, reloaded: reloaded)
        switch saved {
        case .success: say(text)
        case .failure(let failure): fail(text + " " + Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    /// Back to the defaults of these playback options (every one unless named): what is saved
    /// for them is forgotten, the others stay. Where the agent takes `null` in `set-options` (it
    /// reports `wallpaper.optionsSet`, contract "Clarifications"), they are put back while the
    /// wallpaper runs, also on a display that plays a playlist. With an agent of before, a
    /// wallpaper that shows on its own is set again with the options that stay (a `set` without
    /// the others is what puts their defaults, and the frame-rate limit of the rules, back in
    /// force); a display that plays a playlist keeps it, and the playlist is handed over again.
    func resetOptions(itemID: String, names: [OptionName] = OptionName.allCases,
                      done doneText: ((_ restarted: Int, _ live: Int) -> String)? = nil) async {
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
        if let blocked = optionsBlocked(subject: before) {
            fail(blocked)
            return
        }
        let every = Set(names) == Set(OptionName.allCases)
        let playbackOnly = Set(names) == Set(OptionName.playbackSection)
        let showing = displaysShowing(folder: before.folderPath)
        let explicit = showing.contains { display in names.contains { setExplicitly($0, on: display.wallpaper, saved: before.saved.options) } }
        guard !before.saved.options.keeping(names).isEmpty || explicit else {
            say(doneText != nil ? Text.propertiesAndOptionsResetNothing : playbackOnly ? Text.playbackOptionsResetNothing : Text.optionsResetNothing)
            return
        }
        let remaining = before.saved.options.removing(names)
        let saved = await library.run { try $0.changeSettings(key: itemID) { $0.options = remaining } }
        if case .failure(let failure) = saved {
            fail(Text.settingsNotSaved(Text.failure(failure)))
            return
        }
        markPlaylists(holding: itemID)
        var subject = before
        subject.saved.options = remaining
        var restarted = 0
        var live = 0
        var later = 0
        for display in showing {
            let result: Result<AgentReply, AgentClientError>
            if display.wallpaper?.optionsSet != nil {
                // Put back while it runs, playlist or not: nothing starts over.
                // The default loudness of the window (rule 8) is not the agent's own: it is named
                // instead of taken back.
                let named = names.contains(.volume) ? soundDefault.requestVolume : nil
                let cleared = names.filter { snapshot?.knows($0) == true && !(named != nil && $0 == .volume) }
                var answer: Result<AgentReply, AgentClientError>?
                if !cleared.isEmpty, let change = try? AgentRequest.resetOptions(cleared, display: display.id) { answer = await request(change) }
                if let named, answer.map({ (try? $0.get().ok) == true }) ?? true,
                   let change = try? AgentRequest.setOptions([OptionName.volume.rawValue: .number(named)], display: display.id) {
                    answer = await request(change)
                }
                guard let answer else { continue }
                result = answer
                live += 1
            } else if display.playlist == nil {
                result = await setAgain(subject, display: display)
                restarted += 1
            } else {
                later += 1
                continue
            }
            guard case .success(let reply) = result, reply.ok else {
                _ = conclude(result, success: "")
                await refreshPanel(itemID)
                return
            }
            if let state = reply.state { agent = .running(state) }
        }
        await refreshPanel(itemID)
        let done = doneText?(restarted, live) ?? (playbackOnly && !every ? Text.playbackOptionsReset(displays: restarted, live: live)
            : Text.optionsReset(displays: restarted, live: live))
        say([done, later > 0 ? Text.playlistTakesLater(displays: later) : nil].compactMap { $0 }.joined(separator: " "))
    }

    // MARK: - The scene engine

    /// The scene engine of a wallpaper: `auto` (nil) or one the agent lists. Saved for the
    /// wallpaper; where it shows on its own, the scene is set again with the choice and starts
    /// over. A display that plays a playlist keeps it and gets the playlist again.
    func setEngine(itemID: String, engine: String?) async {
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
        guard let snapshot else {
            fail(Text.enginesNeedAgent)
            return
        }
        guard snapshot.can("scene-engines") else {
            fail(Text.enginesNotInAgent)
            await refreshPanel(itemID)
            return
        }
        let showing = displaysShowing(folder: before.folderPath)
        let kind = showing.first?.wallpaper.map { ItemKind(name: $0.kind) } ?? before.shownKind
        guard kind == .scene else {
            fail(Text.engineOnlyForScenes)
            await refreshPanel(itemID)
            return
        }
        let wanted = engine.flatMap { $0.isEmpty || $0 == "auto" ? nil : $0 }
        if let wanted {
            guard let known = snapshot.sceneEngines.first(where: { $0.name == wanted }) else {
                fail(Text.engineUnknown(wanted))
                await refreshPanel(itemID)
                return
            }
            guard known.available else {
                fail(Text.engineNotInstalled(wanted))
                await refreshPanel(itemID)
                return
            }
        }
        var subject = before
        subject.saved.engine = wanted
        var done = 0
        for display in showing where display.playlist == nil {
            let result = await setAgain(subject, display: display)
            guard case .success(let reply) = result, reply.ok else {
                // Refused: the choice is not saved, and the agent's words say why.
                var code: String?
                if case .success(let refused) = result { code = refused.code }
                _ = conclude(result, success: "", appending: Text.sceneBaseReason(base, code: code))
                await refreshPanel(itemID)
                return
            }
            if let state = reply.state { agent = .running(state) }
            done += 1
        }
        let saved = await library.run { try $0.changeSettings(key: itemID) { $0.engine = wanted } }
        markPlaylists(holding: itemID)
        await refreshPanel(itemID)
        let later = showing.filter { $0.playlist != nil }.count
        let text = [Text.engineChanged(wanted, displays: done), later > 0 ? Text.playlistTakesLater(displays: later) : nil].compactMap { $0 }.joined(separator: " ")
        switch saved {
        case .success: say(text)
        case .failure(let failure): fail(text + " " + Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    // MARK: - Rules

    /// Changes one rule of the agent. The rules live in the agent; the window shows what it reports.
    func setRule(_ name: AgentRules.Name, value: PropertyValue) async {
        await refreshAgentState()
        guard let snapshot else {
            fail(Text.rulesNeedAgent)
            return
        }
        guard snapshot.can("rules") else {
            fail(Text.rulesNotInAgent)
            return
        }
        // Nothing is sent for a rule whose capability the agent does not list.
        if let capability = name.capability, !snapshot.can(capability) {
            fail(Text.ruleNotInAgent(name))
            return
        }
        guard let accepted = AgentRules.accepted(name, value), let change = try? AgentRequest.setRules([name.rawValue: accepted]) else {
            fail(Text.ruleRefused(name))
            return
        }
        _ = conclude(await request(change), success: Text.ruleChanged(name, accepted))
    }
}
