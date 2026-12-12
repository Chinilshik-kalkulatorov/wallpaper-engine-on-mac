import Foundation

// The settings of one wallpaper: its user properties, its sound and, for a web wallpaper, the
// permission to reach the outside network. A change is carried out at once on every display that
// shows the wallpaper and saved in the library, so it comes back when the wallpaper is applied
// again (`AppModel.ApplyPlan`).

/// What the settings panel shows of one wallpaper.
public struct SettingsView: Equatable, Sendable {
    public var itemID: String
    public var title: String
    /// The kind that is shown (for a preset, the kind of the item it is built on).
    public var kind: ItemKind
    public var isPresent: Bool
    /// Every declared property with the value in force.
    public var properties: [PropertyDescription]
    /// True when the list is the agent's own (the wallpaper is on a display); false when it was
    /// read from the item with WEKit.
    public var fromAgent: Bool
    /// The displays that show this wallpaper now.
    public var showingOn: [UInt32]
    public var soundOn: Bool
    /// Only a web wallpaper has the switch.
    public var offersNetwork: Bool
    public var networkAllowed: Bool
    /// What the wallpaper tried to reach, as the agent counts it; nil while it is not showing.
    public var network: WebNetworkInfo?
    /// The owner has saved property values: "Сбросить" has something to take back.
    public var hasSavedProperties: Bool
    /// Why there are no properties to show, or what was left out.
    public var note: String?
    /// The playback options and, for a scene, the engine (AppModel+Playback.swift).
    public var playback = PlaybackView()
    /// Why this wallpaper cannot be shown on this Mac at all (a program for Windows); nil for
    /// one that can. The panel then shows this and none of its controls: a control of a
    /// wallpaper that never plays would do nothing.
    public var notPlayable: String?
    /// Increment 6. «Цветовая схема»: the property `schemecolor` when the wallpaper declares
    /// one; it heads «Свойства», as in the Windows version, and is not among `properties`.
    public var schemeColour: PropertyDescription?
    /// The wallpaper reads the sound: the agent says so for one that shows (`readsAudio`); for
    /// one that does not, the library's scan of its files says so for a scene.
    public var readsAudio = false
    /// What the library knows of it as a Workshop file; nil for a stock or local wallpaper.
    public var workshop: WorkshopDetails?
    /// The owner's presets of this wallpaper.
    public var presets: [PresetInfo] = []
    /// «Пресеты Мастерской» can form a search (the wallpaper has a title).
    public var canSearchPresets = false
    /// Round 3: a `file` or `directory` property of this web wallpaper takes a file or folder of
    /// this Mac (the agent lists `web-user-files`): its row offers «Выбрать…».
    public var offersFileProperties = false
    /// 1.1.1 touch-up: the head of the details as Wallpaper Engine shows it; nil for a file that
    /// is not from the Workshop.
    public var head: DetailsHead?
    /// The heart of the details: any wallpaper can be a favourite.
    public var isFavourite = false
    /// 1.1.1 touch-up: the Steam client lists a subscription to this Workshop file (the tile's
    /// own word); the details then say «✓ Вы подписаны», otherwise «Подписаться».
    public var isSubscribed = false
    /// 1.1.1 touch-up: its author removed it from the Workshop (the red mark of the tile).
    public var isGoneFromWorkshop = false

    public var isShowing: Bool { !showingOn.isEmpty }
}

/// The head of the details of an installed Workshop file (1.1.1 touch-up, the Windows look): the
/// author with the avatar and the number of the author's files, the trophy, the stars.
public struct DetailsHead: Sendable, Equatable {
    /// The author's name; nil while it is not known (the public Steam id is then shown).
    public var authorName: String?
    public var authorID: String?
    public var avatarAddress: String?
    /// How many files the author has in the Workshop (the page «Другие работы автора» says it).
    public var authorWorks: Int?
    public var approved = false
    /// 0 to 5; nil while Steam has too few ratings or none was read.
    public var stars: Int?
    public var ratingCount: Int64?

    public init(authorName: String? = nil, authorID: String? = nil, avatarAddress: String? = nil, authorWorks: Int? = nil, approved: Bool = false,
                stars: Int? = nil, ratingCount: Int64? = nil) {
        self.authorName = authorName
        self.authorID = authorID
        self.avatarAddress = avatarAddress
        self.authorWorks = authorWorks
        self.approved = approved
        self.stars = stars
        self.ratingCount = ratingCount
    }
}

extension AppModel {
    // MARK: - What the panel shows

    /// The displays that show the wallpaper whose files lie in this folder.
    func displaysShowing(folder: String?) -> [DisplayInfo] {
        guard let folder else { return [] }
        return displays.filter { $0.wallpaper?.source == folder }
    }

    /// The panel's content: what the library holds of the chosen wallpaper, joined with what the
    /// agent reports for the displays that show it.
    public var settingsView: SettingsView? {
        guard let subject = settingsSubject, subject.key == settingsItemID else { return nil }
        let showing = displaysShowing(folder: subject.folderPath)
        let shown = showing.first?.wallpaper
        var properties: [PropertyDescription] = []
        var fromAgent = false
        var notes: [String] = []
        var kind = subject.shownKind
        if let shown {
            // The agent lists the properties of a wallpaper that is showing, with the values in force.
            properties = shown.properties
            fromAgent = true
            let reported = ItemKind(name: shown.kind)
            if reported != .unknown { kind = reported }
            let remarks = shown.issues.filter { !Text.isOrdinaryItemRemark($0) }
            if !remarks.isEmpty { notes.append(Text.settingsIssues(remarks)) }
        } else if let declaration = subject.declaration {
            let fitted = declaration.applying(subject.saved.properties)
            properties = fitted.properties
            if !fitted.dropped.isEmpty { notes.append(Text.settingsDropped(fitted.dropped)) }
            if !declaration.skippedPresetValues.isEmpty { notes.append(Text.presetValuesSkipped(declaration.skippedPresetValues)) }
            if !declaration.issues.isEmpty { notes.append(Text.settingsIssues(declaration.issues)) }
        } else if subject.folderPath == nil {
            notes.append(Text.settingsNotDownloaded)
        } else if let failure = subject.declarationFailure {
            notes.append(Text.declarationFailed(failure))
        }
        if properties.isEmpty, notes.isEmpty { notes.append(Text.propertiesNone) }
        let hasOverrides = properties.contains { $0.source == "override" }
        // A property the item shows only under a condition (`effect.value === 'visor'`) is shown
        // only while that holds, as Wallpaper Engine does. The agent's list carries no
        // conditions: they are taken from what the item declares.
        if fromAgent, let declared = subject.declaration?.properties {
            let conditions = Dictionary(declared.compactMap { property in property.condition.map { (property.name, $0) } }, uniquingKeysWith: { first, _ in first })
            for index in properties.indices { properties[index].condition = conditions[properties[index].name] }
        }
        properties = PropertyCondition.visible(properties)
        // «Цветовая схема» heads the section (the Windows version's order).
        var schemeColour: PropertyDescription?
        if let index = properties.firstIndex(where: { $0.name.lowercased() == "schemecolor" }) {
            schemeColour = properties.remove(at: index)
            schemeColour?.label = Text.schemeColourLabel
        }
        let playback = playbackView(subject: subject, kind: kind, showing: showing)
        if subject.folderPath != nil, shown == nil, Text.kindNotPlayable(kind, title: subject.title) != nil {
            var view = SettingsView(itemID: subject.key, title: subject.title, kind: kind, isPresent: true, properties: [], fromAgent: false,
                                    showingOn: [], soundOn: false, offersNetwork: false, networkAllowed: false, network: nil,
                                    hasSavedProperties: false, note: nil, playback: PlaybackView(), notPlayable: Text.windowsProgramNote)
            view.workshop = subject.workshop
            view.head = detailsHead(subject.workshop)
            let entry = items.first(where: { $0.id == subject.key })
            view.isFavourite = entry?.isFavourite ?? subject.workshop?.isFavourite ?? false
            view.isSubscribed = entry?.isSubscribed ?? false
            return view
        }
        var view = SettingsView(
            itemID: subject.key, title: subject.title, kind: kind, isPresent: subject.folderPath != nil,
            properties: properties, fromAgent: fromAgent, showingOn: showing.map(\.id),
            soundOn: shown.flatMap(\.muted).map { !$0 } ?? (subject.saved.soundOn ?? soundDefault.on),
            offersNetwork: kind == .web,
            networkAllowed: shown?.allowNetwork ?? subject.saved.networkAllowed,
            network: shown?.network,
            hasSavedProperties: !subject.saved.properties.isEmpty || hasOverrides,
            note: notes.isEmpty ? nil : notes.joined(separator: " "), playback: playback)
        view.schemeColour = schemeColour
        // The agent's word for a wallpaper that shows (a page registers its listener only while
        // it runs); the files' for a scene that does not.
        view.readsAudio = showing.contains { $0.wallpaper?.readsAudio == true } || (shown?.readsAudio == nil && kind == .scene && subject.readsAudioByFiles)
        view.workshop = subject.workshop
        view.head = detailsHead(subject.workshop)
        let entry = items.first(where: { $0.id == subject.key })
        view.isFavourite = entry?.isFavourite ?? subject.workshop?.isFavourite ?? false
        view.isSubscribed = entry?.isSubscribed ?? false
        view.isGoneFromWorkshop = entry?.isGoneFromWorkshop ?? false
        view.presets = subject.presets
        view.canSearchPresets = workshopSite.presetSearchAddress(title: subject.title) != nil
        view.offersFileProperties = kind == .web && subject.folderPath != nil && snapshot?.can(RoundThreeCapability.webUserFiles) == true
        return view
    }

    /// Reads what the library holds of a wallpaper into the panel. A reading that was overtaken by
    /// a newer choice is dropped.
    func loadSettingsSubject(_ key: String) async {
        settingsGeneration += 1
        let generation = settingsGeneration
        let result = await library.run { try $0.settingsSubject(key: key) }
        guard generation == settingsGeneration, settingsItemID == key else { return }
        switch result {
        case .success(let subject):
            if subject != settingsSubject {
                settingsSubject = subject
                changed()
            }
        case .failure:
            if settingsSubject != nil {
                settingsSubject = nil
                changed()
            }
        }
    }

    /// The head of the details from what the library holds and what the item page said.
    func detailsHead(_ details: WorkshopDetails?) -> DetailsHead? {
        guard let details else { return nil }
        let page = installedItemPages[details.workshopID]
        let creator = page?.creator ?? details.author
        let name = (page?.authorName ?? details.authorName).map { DisplayText.clean($0, limit: 80) }.flatMap { $0.isEmpty ? nil : $0 }
        var stars = page?.ratingStars
        if stars == nil, let rating = details.starRating, rating >= 0 { stars = Int(rating.rounded()) }
        return DetailsHead(authorName: name, authorID: creator, avatarAddress: page?.authorAvatarURL,
                           authorWorks: creator.flatMap { workshop.authorCounts[$0] },
                           approved: details.approved || page?.isApproved == true, stars: stars.map { min(5, max(0, $0)) }, ratingCount: page?.ratingCount)
    }

    /// 1.1.1 touch-up: the item page of an installed Workshop file, for the head of its details
    /// (author, avatar, stars) and the number of the author's files. What the catalogue holds (up
    /// to 7 days) shows at once; Steam is asked once a run per file, behind what he looks at, and
    /// only when that is older than its fresh hour.
    func loadInstalledItemPage(_ key: String) async {
        guard settingsItemID == key, let id = settingsSubject?.workshop?.workshopID else { return }
        let catalog = library.catalog
        if let held = await catalog.cachedDetails(id: id) {
            if installedItemPages[id] != held {
                installedItemPages[id] = held
                changed()
            }
            await learnAuthorCount(held.creator ?? settingsSubject?.workshop?.author)
            if !(held.staleness?.isStale ?? false) { return }
        }
        guard installedItemPagesAsked.insert(id).inserted else { return }
        do {
            let fresh = try await catalog.details(id: id, policy: .normal, priority: .prefetch)
            installedItemPages[id] = fresh
            changed()
            await learnAuthorCount(fresh.creator ?? settingsSubject?.workshop?.author)
        } catch {
            // The head shows what the library knows; the file is not asked again in this run.
            await learnAuthorCount(settingsSubject?.workshop?.author)
        }
    }

    func showSettings(itemID: String?) async {
        guard itemID != settingsItemID || (itemID != nil && settingsSubject == nil) else { return }
        withdrawRefusal(unlessFor: itemID)
        settingsItemID = itemID
        guard let itemID else {
            settingsGeneration += 1
            settingsSubject = nil
            changed()
            return
        }
        if settingsSubject?.key != itemID {
            settingsSubject = nil
            changed()
        }
        await loadSettingsSubject(itemID)
        if fetchesInstalledItemPages { await loadInstalledItemPage(itemID) }
    }

    /// The subject of an action: the one in the panel when it is the same wallpaper, otherwise read
    /// from the library.
    func subject(for itemID: String) async -> SettingsSubject? {
        if case .success(let subject) = await library.run({ try $0.settingsSubject(key: itemID) }) { return subject }
        return nil
    }

    /// After a change: the panel shows what is saved now.
    func refreshPanel(_ itemID: String) async {
        if settingsItemID == itemID { await loadSettingsSubject(itemID) }
    }

    /// The freshest state of the agent before a change that depends on what is showing.
    func refreshAgentState() async {
        if case .success(let reply) = await send(.status, timeout: 3), let state = reply.state {
            agent = .running(state)
        }
    }

    // MARK: - Properties

    /// Changes one user property of a wallpaper. On every display that shows it the value is set
    /// while it runs (`set-properties`); then it is saved, so it comes back with the wallpaper. A
    /// value the wallpaper does not take changes nothing and is not saved.
    func setProperty(itemID: String, name: String, value: PropertyValue) async {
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
        let showing = displaysShowing(folder: subject.folderPath)
        // The agent's list for a wallpaper that is showing, the item's own otherwise.
        let declared = showing.first?.wallpaper.map(\.properties).flatMap { $0.isEmpty ? nil : $0 } ?? subject.declaration?.properties ?? []
        guard let property = declared.first(where: { $0.name == name }), property.settable else {
            fail(Text.propertyUnknown(name))
            await refreshPanel(itemID)
            return
        }
        guard let accepted = property.accepted(value) else {
            fail(Text.propertyValueRefused(property.label))
            await refreshPanel(itemID)
            return
        }
        var needed = false
        for display in showing {
            let result: Result<AgentReply, AgentClientError>
            if snapshot?.canSetProperties == true {
                guard let change = try? AgentRequest.setProperties([name: accepted], display: display.id) else {
                    fail(Text.propertyValueRefused(property.label))
                    return
                }
                result = await request(change)
            } else {
                // An agent without the request: the item is set again with the value among its
                // overrides, and playback starts over.
                guard var wallpaper = display.wallpaper, let source = wallpaper.source,
                      let again = { () -> AgentRequest? in
                          wallpaper.propertyOverrides[name] = accepted
                          return try? AgentRequest.setAgain(wallpaper, path: source, display: display.id, muted: wallpaper.muted ?? true)
                      }() else { continue }
                result = await request(again)
                needed = true
            }
            guard case .success(let reply) = result, reply.ok else {
                // Refused or unreachable: nothing is saved, and the panel shows the value in force.
                _ = conclude(result, success: "")
                await refreshPanel(itemID)
                return
            }
            if let state = reply.state { agent = .running(state) }
        }
        let saved = await library.run { try $0.changeSettings(key: itemID) { $0.properties[name] = accepted } }
        markPlaylists(holding: itemID)
        await refreshPanel(itemID)
        var text = Text.propertyApplied(property.label, displayText(of: accepted, for: property), displays: showing.count)
        if needed { text += " " + Text.propertiesNeededReload }
        switch saved {
        case .success: say(text)
        case .failure(let failure): fail(text + " " + Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    /// The value as the panel words it: the label of a chosen option, да/нет, the number.
    func displayText(of value: PropertyValue, for property: PropertyDescription) -> String {
        if let option = property.options.first(where: { $0.value == value }), !option.label.isEmpty { return option.label }
        if case .bool(let flag) = value { return flag ? Text.valueYes : Text.valueNo }
        return value.plainText
    }

    /// Shows the wallpaper again on one display with what is saved for it now (after a reset or a
    /// change of the network switch, which only a `set` can carry). The sound stays as it is there.
    func setAgain(_ subject: SettingsSubject, display: DisplayInfo) async -> Result<AgentReply, AgentClientError> {
        guard let folder = subject.folderPath else { return .failure(.malformedReply(Text.itemGone)) }
        let plan = ApplyPlan(subject: subject, kind: subject.kind, sound: soundDefault)
        let muted = display.wallpaper?.muted ?? plan.muted
        func again(legacyOnly: Bool) -> AgentRequest? {
            try? AgentRequest.set(path: folder, display: display.id, muted: muted, properties: plan.properties,
                                  allowNetwork: plan.allowNetwork, options: plan.optionValues(for: snapshot, legacyOnly: legacyOnly),
                                  engine: plan.engineName(for: snapshot))
        }
        guard let first = again(legacyOnly: false) else {
            return .failure(.malformedReply(Text.requestNotEncodable("set")))
        }
        let result = await request(first)
        // An agent that refuses Wallpaper Engine's options by name: once more without them.
        if Self.refusedUnknownOption(result), let older = again(legacyOnly: true) { return await request(older) }
        return result
    }

    /// Back to the values the wallpaper declares: the saved values are forgotten, and where the
    /// wallpaper is showing it is shown again without them (a `set` without values is what puts
    /// the declared ones, and for a preset the preset's, back in force). `options` go back to
    /// their defaults with them (the «Сбросить» of «Свойства» names the options of that heading);
    /// when the properties hold nothing to reset, those options are put back as their own reset
    /// does it (while the wallpaper runs, where the agent can).
    func resetProperties(itemID: String, options names: [OptionName] = []) async {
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
        let overridden = showing.contains { $0.wallpaper?.properties.contains { $0.source == "override" } == true
            || $0.wallpaper?.propertyOverrides.isEmpty == false }
        let propertiesToReset = !before.saved.properties.isEmpty || overridden
        let explicit = showing.contains { display in names.contains { display.wallpaper?.optionsSet?.contains($0) == true } }
        let optionsToReset = !names.isEmpty && (!before.saved.options.keeping(names).isEmpty || explicit)
        guard propertiesToReset || optionsToReset else {
            say(names.isEmpty ? Text.propertiesResetNothing : Text.propertiesAndOptionsResetNothing)
            return
        }
        if !propertiesToReset {
            await resetOptions(itemID: itemID, names: names, done: { Text.propertiesAndOptionsReset(displays: $0, live: $1) })
            return
        }
        let remaining = before.saved.options.removing(names)
        let saved = await library.run { try $0.changeSettings(key: itemID) { settings in
            settings.properties = [:]
            settings.options = remaining
        } }
        if case .failure(let failure) = saved {
            fail(Text.settingsNotSaved(Text.failure(failure)))
            return
        }
        var subject = before
        subject.saved.properties = [:]
        subject.saved.options = remaining
        markPlaylists(holding: itemID)
        // A `set` of a single wallpaper would end a playlist: a display that plays one keeps it,
        // and the playlist is handed over again with the new values instead.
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
        let later = showing.filter { $0.playlist != nil }.count
        let text = names.isEmpty ? Text.propertiesReset(displays: done) : Text.propertiesAndOptionsReset(displays: done)
        say([text, later > 0 ? Text.playlistTakesLater(displays: later) : nil].compactMap { $0 }.joined(separator: " "))
    }

    // MARK: - Network and sound

    /// The outside-network switch of a web wallpaper: saved for it, and where it is showing the
    /// page is loaded again with the new permission (the agent takes it only with `set`).
    func setNetwork(itemID: String, allowed: Bool) async {
        busyCount += 1
        changed()
        defer {
            busyCount -= 1
            changed()
        }
        await refreshAgentState()
        guard var subject = await subject(for: itemID) else {
            fail(Text.itemGone)
            return
        }
        let showing = displaysShowing(folder: subject.folderPath)
        let kind = showing.first?.wallpaper.map { ItemKind(name: $0.kind) } ?? subject.shownKind
        guard kind == .web else {
            fail(Text.networkOnlyForWeb)
            await refreshPanel(itemID)
            return
        }
        // The values in force on a display are carried: `set` replaces them.
        if let overrides = showing.first?.wallpaper?.propertyOverrides, !overrides.isEmpty, subject.saved.properties.isEmpty {
            subject.saved.properties = overrides
        }
        subject.saved.networkAllowed = allowed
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
        let saved = await library.run { try $0.changeSettings(key: itemID) { $0.networkAllowed = allowed } }
        markPlaylists(holding: itemID)
        await refreshPanel(itemID)
        let later = showing.filter { $0.playlist != nil }.count
        let text = [Text.networkChanged(allowed, displays: done), later > 0 ? Text.playlistTakesLater(displays: later) : nil].compactMap { $0 }.joined(separator: " ")
        switch saved {
        case .success: say(text)
        case .failure(let failure): fail(text + " " + Text.settingsNotSaved(Text.failure(failure)))
        }
    }

    /// The sound of one wallpaper: switched on every display that shows it and saved for it.
    func setItemSound(itemID: String, on: Bool) async {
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
        let showing = displaysShowing(folder: subject.folderPath)
        for display in showing where (display.wallpaper?.muted ?? true) == on {
            let result = await changeSound(display: display.id, on: on)
            guard case .success(let reply) = result, reply.ok else {
                _ = conclude(result, success: "")
                await refreshPanel(itemID)
                return
            }
            if let state = reply.state { agent = .running(state) }
        }
        let saved = await library.run { try $0.changeSettings(key: itemID) { $0.soundOn = on } }
        // The window's choice: no status that was asked for before it is in force at the agent
        // may take it back (AppModel+SoundFollow.swift).
        if case .success = saved { noteWindowSound(key: itemID, on: on) }
        markPlaylists(holding: itemID)
        await refreshPanel(itemID)
        switch saved {
        case .success: say(Text.itemSoundChanged(on, displays: showing.count))
        case .failure(let failure): fail(Text.itemSoundChanged(on, displays: showing.count) + " " + Text.settingsNotSaved(Text.failure(failure)))
        }
    }
}
