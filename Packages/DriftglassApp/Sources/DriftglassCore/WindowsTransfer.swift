import Foundation
import LibraryKit

// «Перенести с Windows…» (increment 9) as plain values: what the sheet holds, the switches for what
// to bring, the lines it draws, and what «Поставить, как было на Windows» would send to the agent.
// The model (AppModel+Windows.swift) keeps the state; the sheet only draws `WindowsTransferView`.

/// One part of what was chosen that the transfer can leave out: a recognised folder or file the
/// scan names as a place of its own (Wallpaper Engine's folder, a folder of Workshop items, a single
/// item folder, the Workshop manifest, a `config.json` outside Wallpaper Engine's folder). What a
/// part brings is what the transfer of its path alone brings; containers (a Steam library, its
/// `workshop` folder) are not parts, their contents are.
public struct WindowsPart: Sendable, Equatable {
    public var kind: WindowsScan.Place.Kind
    public var path: String

    public init(kind: WindowsScan.Place.Kind, path: String) {
        self.kind = kind
        self.path = path
    }

    static let leafKinds: [WindowsScan.Place.Kind] = [.wallpaperEngine, .itemFolders, .itemFolder, .workshopManifest, .config]

    static func isInside(_ path: String, _ folder: String) -> Bool {
        path != folder && path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// The parts of a scan, in the order it found them: every leaf place that does not lie inside
    /// another one (a `config.json` inside Wallpaper Engine's folder goes with that folder).
    public static func parts(of scan: WindowsScan?) -> [WindowsPart] {
        guard let scan else { return [] }
        let leaves = scan.places.filter { leafKinds.contains($0.kind) }
        var parts: [WindowsPart] = []
        for place in leaves {
            if leaves.contains(where: { $0.path != place.path && isInside(place.path, $0.path) }) { continue }
            if parts.contains(where: { $0.path == place.path }) { continue }
            parts.append(WindowsPart(kind: place.kind, path: place.path))
        }
        return parts
    }

    /// The items of the scan that lie in this part.
    public func items(in scan: WindowsScan) -> [WindowsScan.Item] {
        scan.items.filter { $0.path == path || WindowsPart.isInside($0.path, path) }
    }
}

/// The state of the sheet «Перенести с Windows».
public struct WindowsTransferState: Sendable, Equatable {
    /// What the owner chose in the open panel, absolute paths in his order.
    public var paths: [String] = []
    /// The scan of everything chosen: what the switches are made from.
    public var fullScan: WindowsScan?
    /// The scan of what the switches leave in: exactly what «Перенести» does.
    public var scan: WindowsScan?
    /// The parts switched off, by path.
    public var excluded: Set<String> = []
    public var scanning = false
    public var working = false
    public var stopRequested = false
    /// The last step the transfer reported while it works; nil before and after.
    public var progress: WindowsTransferProgress?
    /// The last step of the last transfer, kept after it ended.
    public var lastProgress: WindowsTransferProgress?
    /// How many steps the last transfer reported.
    public var progressSteps = 0
    public var result: WindowsImportResult?
    /// Why the scan or the transfer could not be done at all.
    public var failure: String?
    /// «Поставить, как было на Windows» is under way.
    public var applying = false
    /// What it did, in words.
    public var applied: String?
    public var appliedIsError = false

    public init() {}

    public var parts: [WindowsPart] { WindowsPart.parts(of: fullScan) }

    /// What the transfer is given: the chosen paths while every part is on, otherwise the paths of
    /// the parts that are on.
    public var effectivePaths: [String] {
        guard !excluded.isEmpty else { return paths }
        return parts.filter { !excluded.contains($0.path) }.map(\.path)
    }

    public func isOn(_ part: WindowsPart) -> Bool { !excluded.contains(part.path) }
}

/// What the sheet draws.
public struct WindowsTransferView: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public let text: String
        /// Smaller, grey, under the line.
        public let detail: String?
        public let isWarning: Bool

        public init(_ text: String, detail: String? = nil, warning: Bool = false) {
            self.text = text
            self.detail = detail
            self.isWarning = warning
        }
    }

    public struct Section: Sendable, Equatable {
        public let title: String
        public let lines: [Line]
    }

    public struct Switch: Sendable, Equatable {
        public let path: String
        public let title: String
        public let detail: String
        public let isOn: Bool
    }

    /// What was chosen, in one line.
    public var chosen = Text.windowsNothingChosen
    public var switches: [Switch] = []
    public var switchesEnabled = false
    public var sections: [Section] = []
    public var state: String?
    public var stateIsError = false
    public var canChoose = true
    public var canTransfer = false
    public var canStop = false
    public var showsProgress = false
    public var progressText = ""
    public var progressDone: Double = 0
    public var progressTotal: Double = 0
    /// «Поставить, как было на Windows»: shown after a transfer that brought a selection.
    public var showsApply = false
    public var canApply = false
    public var applyNote: String?
    public var applyNoteIsError = false
    public var canClose = true

    /// `mask` hides the home folder in paths. `agentAnswers`: an agent is running (the button
    /// needs it).
    public static func make(_ state: WindowsTransferState, agentAnswers: Bool, mask hide: (String) -> String) -> WindowsTransferView {
        var view = WindowsTransferView()
        if !state.paths.isEmpty { view.chosen = Text.windowsChosen(state.paths.map(hide)) }
        // Paths below a chosen folder are shown from that folder's name on.
        let roots = state.fullScan?.roots ?? []
        func mask(_ path: String) -> String {
            for root in roots where path == root || WindowsPart.isInside(path, root) {
                let name = (root as NSString).lastPathComponent
                return path == root ? name : name + String(path.dropFirst(root.count))
            }
            return hide(path)
        }
        view.canChoose = !state.working && !state.scanning && !state.applying
        view.canClose = !state.working
        if let full = state.fullScan {
            view.switches = state.parts.map { part in
                Switch(path: part.path, title: Text.windowsPartTitle(part.kind, path: mask(part.path)),
                       detail: Text.windowsPartDetail(part, scan: full), isOn: state.isOn(part))
            }
        }
        view.switchesEnabled = !state.working && !state.scanning && state.result == nil && view.switches.count > 1

        if state.working {
            view.showsProgress = true
            view.canStop = !state.stopRequested
            if let progress = state.progress {
                view.progressText = Text.windowsProgress(progress)
                view.progressDone = Double(progress.bytesTotal > 0 ? progress.bytesDone : Int64(progress.done))
                view.progressTotal = Double(progress.bytesTotal > 0 ? progress.bytesTotal : Int64(progress.total))
            } else {
                view.progressText = Text.windowsStarting
            }
            view.state = state.stopRequested ? Text.windowsStopping : nil
            if let scan = state.scan { view.sections = scanSections(scan, mask: mask) }
            return view
        }
        if let failure = state.failure {
            view.state = failure
            view.stateIsError = true
        }
        if state.scanning {
            view.state = Text.windowsScanning
            return view
        }
        if let result = state.result {
            view.sections = resultSections(result, mask: mask)
            let summary = LibraryPresentation.windowsMessage(result)
            view.state = summary.text
            view.stateIsError = summary.isError
            if result.selection.contains(where: { $0.itemKey != nil || $0.playlist != nil }) {
                view.showsApply = true
                view.canApply = agentAnswers && !state.applying
                if state.applying {
                    view.applyNote = Text.windowsApplying
                } else if let applied = state.applied {
                    view.applyNote = applied
                    view.applyNoteIsError = state.appliedIsError
                } else {
                    view.applyNote = agentAnswers ? Text.windowsApplyNote : Text.windowsApplyNeedsAgent
                    view.applyNoteIsError = !agentAnswers
                }
            }
            return view
        }
        guard let scan = state.scan else {
            if state.fullScan != nil, state.effectivePaths.isEmpty {
                view.state = Text.windowsAllSwitchedOff
                view.stateIsError = true
            }
            return view
        }
        view.sections = scanSections(scan, mask: mask)
        view.canTransfer = scan.foundAnything && !state.effectivePaths.isEmpty
        if !scan.foundAnything, state.failure == nil {
            view.state = Text.windowsNothingFound
            view.stateIsError = true
        }
        return view
    }

    // MARK: - The lines of a scan

    static func titleOf(_ item: WindowsScan.Item) -> String {
        let title = DisplayText.clean(item.title)
        return title.isEmpty ? DisplayText.clean(item.folderName) : title
    }

    /// Item titles by scan reference, library key and Workshop id, for the notes (LibraryKit names
    /// an item by its reference while it scans, by its library key once it is in the library).
    static func titles(_ scan: WindowsScan, copied: [WindowsImportResult.Copied] = []) -> [String: String] {
        var titles: [String: String] = [:]
        for item in scan.items where item.plan != .duplicate {
            let title = titleOf(item)
            for key in [item.reference, item.libraryKey, item.workshopID].compactMap({ $0 }) where !key.isEmpty && titles[key] == nil {
                titles[key] = title
            }
        }
        for item in copied where !item.key.isEmpty && titles[item.key] == nil {
            let title = DisplayText.clean(item.title)
            if !title.isEmpty { titles[item.key] = title }
        }
        for item in scan.items where titles[item.reference] == nil { titles[item.reference] = titleOf(item) }
        return titles
    }

    public static func scanSections(_ scan: WindowsScan, mask: (String) -> String) -> [Section] {
        var sections: [Section] = []
        let usable = scan.items.filter { $0.plan != .duplicate }

        // The item folders.
        var items: [Line] = []
        for origin in [WindowsScan.Item.Origin.workshop, .own, .loose, .stock] {
            let group = usable.filter { $0.origin == origin }
            guard !group.isEmpty else { continue }
            let bytes = group.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let inLibrary = group.filter { $0.plan == .inLibrary }.count
            let ordered = group.sorted { ($0.order ?? Int.max, titleOf($0)) < ($1.order ?? Int.max, titleOf($1)) }
            let shown = ordered.prefix(12).map { Text.windowsItemLine(titleOf($0), bytes: $0.sizeBytes, plan: $0.plan) }
            var detail = shown.joined(separator: "\n")
            if ordered.count > 12 { detail += "\n" + Text.andMore(ordered.count - 12) }
            items.append(Line(Text.windowsItemsLine(origin, count: group.count, bytes: bytes, inLibrary: inLibrary), detail: detail))
        }
        for plan in [WindowsScan.Item.Plan.doesNotFit, .unusable] {
            let count = usable.filter { $0.plan == plan }.count
            if count > 0 { items.append(Line(Text.windowsItemsWithPlan(plan, count: count), warning: true)) }
        }
        let duplicates = scan.items.count - usable.count
        if duplicates > 0 { items.append(Line(Text.windowsItemsWithPlan(.duplicate, count: duplicates))) }
        if items.isEmpty { items.append(Line(Text.windowsNoItems)) }
        sections.append(Section(title: Text.windowsItemsTitle, lines: items))

        // The base installation.
        var base: [Line] = []
        if let found = scan.base {
            base.append(Line(Text.windowsBaseLine(found), warning: found.plan == .doesNotFit))
        } else if !scan.libraryHasBase {
            base.append(Line(Text.windowsNoBase))
        } else {
            base.append(Line(Text.windowsBaseInLibrary))
        }
        sections.append(Section(title: Text.windowsBaseTitle, lines: base))

        // The subscriptions of the Workshop manifest.
        var subscriptions: [Line] = []
        if scan.subscriptions.manifests.isEmpty {
            subscriptions.append(Line(Text.windowsNoManifest))
        } else {
            subscriptions.append(Line(Text.windowsSubscriptionsLine(scan.subscriptions)))
            if scan.subscriptions.installedNotSubscribed > 0 {
                subscriptions.append(Line(Text.windowsInstalledNotSubscribed(scan.subscriptions.installedNotSubscribed)))
            }
        }
        sections.append(Section(title: Text.windowsSubscriptionsTitle, lines: subscriptions))

        // config.json: playlists, settings, the monitors.
        if let config = scan.config {
            sections.append(Section(title: Text.windowsConfigTitle, lines: [Line(Text.windowsConfigLine(config, path: mask(config.path)))]))
        }
        if !scan.playlists.isEmpty {
            sections.append(Section(title: Text.windowsPlaylistsTitle, lines: scan.playlists.map { Line(Text.windowsPlaylistLine($0)) }))
        }
        if scan.settings.wallpapers > 0 || scan.settings.presets > 0 {
            sections.append(Section(title: Text.windowsSettingsTitle, lines: [Line(Text.windowsSettingsLine(scan.settings))]))
        }
        if !scan.selection.entries.isEmpty {
            var lines = scan.selection.entries.enumerated().map { index, entry in
                Line(Text.windowsMonitorLine(entry, recommended: index == scan.selection.recommended))
            }
            if let layout = scan.selection.layout, let words = Text.windowsLayoutLine(layout) { lines.append(Line(words)) }
            lines.append(Line(Text.windowsSelectionNotApplied))
            sections.append(Section(title: Text.windowsSelectionTitle, lines: lines))
        }

        // Space.
        sections.append(Section(title: Text.windowsSpaceTitle, lines: [Line(Text.windowsSpaceLine(scan.space), warning: scan.space.notFittingCount > 0)]))

        // What was not understood.
        if !scan.notes.isEmpty {
            sections.append(Section(title: Text.windowsNotesTitle, lines: noteLines(scan.notes, titles: titles(scan), playlists: Set(scan.playlists.map(\.name)), mask: mask)))
        }
        return sections
    }

    /// The codes shown first and in orange: something the owner may want to act on.
    static let warningCodes: Set<WindowsNote.Code> = [.doesNotFit, .failed, .cancelled, .notParsed, .unreadable, .tooLarge]
    /// How many notes get a line of their own.
    static let notesShownOneByOne = 40
    /// How many names one line of the rest lists in its detail.
    static let namesPerGroup = 250

    /// The warnings first, then the rest in LibraryKit's order. The first `notesShownOneByOne`
    /// get a line each; the others are grouped by their reason, one line per reason with the count,
    /// and every one of them is named in that line's detail.
    static func noteLines(_ notes: [WindowsNote], titles: [String: String], playlists: Set<String> = [], mask: (String) -> String) -> [Line] {
        let ordered = notes.enumerated().sorted { left, right in
            let l = warningCodes.contains(left.element.code) ? 0 : 1
            let r = warningCodes.contains(right.element.code) ? 0 : 1
            return (l, left.offset) < (r, right.offset)
        }.map(\.element)
        var lines = ordered.prefix(notesShownOneByOne).map { note in
            Line(Text.windowsNoteLine(note, titles: titles, playlists: playlists, mask: mask), detail: DisplayText.clean(mask(note.text), limit: 300),
                 warning: warningCodes.contains(note.code))
        }
        var groups: [(reason: String, warning: Bool, names: [String])] = []
        for note in ordered.dropFirst(notesShownOneByOne) {
            let reason = Text.windowsNoteReason(note, playlists: playlists)
            let name = Text.windowsNoteSubject(note, titles: titles, playlists: playlists, mask: mask) ?? DisplayText.clean(mask(note.text), limit: 160)
            if let index = groups.firstIndex(where: { $0.reason == reason }) {
                groups[index].names.append(name)
            } else {
                groups.append((reason, warningCodes.contains(note.code), [name]))
            }
        }
        for group in groups {
            var detail = group.names.prefix(namesPerGroup).joined(separator: "\n")
            if group.names.count > namesPerGroup { detail += "\n" + Text.andMore(group.names.count - namesPerGroup) }
            lines.append(Line(Text.windowsNotesMore(group.names.count, reason: group.reason), detail: detail, warning: group.warning))
        }
        return lines
    }

    // MARK: - The lines of a result

    public static func resultSections(_ result: WindowsImportResult, mask: (String) -> String) -> [Section] {
        var sections: [Section] = []
        var copied: [Line] = []
        if let base = result.base { copied.append(Line(Text.windowsBaseCopied(base.stockItems ?? 0, bytes: base.sizeBytes))) }
        let made = result.copied.filter { $0.action != .unchanged }
        let same = result.copied.filter { $0.action == .unchanged }
        if !made.isEmpty {
            let detail = made.prefix(15).map { Text.windowsCopiedTitle(DisplayText.clean($0.title).isEmpty ? $0.key : DisplayText.clean($0.title), bytes: $0.sizeBytes) }
                .joined(separator: "\n") + (made.count > 15 ? "\n" + Text.andMore(made.count - 15) : "")
            copied.append(Line(Text.windowsCopiedLine(made.count, bytes: made.reduce(Int64(0)) { $0 + $1.sizeBytes }), detail: detail))
        }
        if !same.isEmpty { copied.append(Line(Text.windowsUnchangedLine(same.count))) }
        if copied.isEmpty { copied.append(Line(Text.windowsNothingCopied)) }
        sections.append(Section(title: Text.windowsCopiedTitleSection, lines: copied))

        if let wanted = result.wantedList {
            sections.append(Section(title: Text.windowsWantedTitle, lines: [Line(Text.windowsWantedLine(wanted))]))
        }
        if !result.playlists.isEmpty {
            sections.append(Section(title: Text.windowsPlaylistsTitle, lines: result.playlists.map { Line(Text.windowsPlaylistOutcome($0)) }))
        }
        if !result.settingsSaved.isEmpty || result.presetsSaved > 0 {
            sections.append(Section(title: Text.windowsSettingsTitle, lines: [Line(Text.windowsSettingsSaved(result.settingsSaved.count, presets: result.presetsSaved))]))
        }
        if !result.skipped.isEmpty {
            sections.append(Section(title: Text.windowsSkippedTitle, lines: noteLines(result.skipped, titles: titles(result.scan, copied: result.copied),
                                                                                          playlists: Set(result.scan.playlists.map(\.name)), mask: mask)))
        }
        return sections
    }
}

/// What «Поставить, как было на Windows» sends: for the displays this Mac has, what was selected on
/// the monitors of Windows, as far as the library holds it and the agent understands it.
public struct WindowsSelectionPlan: Sendable, Equatable {
    public enum Target: Sendable, Equatable {
        case item(key: String)
        case playlist(name: String)
    }

    public struct Step: Sendable, Equatable {
        /// nil: every display.
        public var display: UInt32?
        public var target: Target
        /// The Windows monitor it comes from.
        public var monitor: String
    }

    /// Sent first when set (several displays and an agent with `layout`).
    public var layout: DisplayLayout?
    public var steps: [Step] = []
    /// What is not sent, and why, in words.
    public var notes: [String] = []

    /// The displays in the order Windows numbers its monitors: the main display first, then from
    /// left to right.
    public static func ordered(_ displays: [DisplayInfo]) -> [DisplayInfo] {
        displays.sorted { left, right in
            let leftMain = left.isMain == true, rightMain = right.isMain == true
            if leftMain != rightMain { return leftMain }
            let leftX = left.frame?.x ?? 0, rightX = right.frame?.x ?? 0
            if leftX != rightX { return leftX < rightX }
            return left.id < right.id
        }
    }

    /// `present`: keys of wallpapers that are here and can play. `currentLayout`: the agent's.
    public static func make(_ result: WindowsImportResult, displays: [DisplayInfo], currentLayout: String?, canLayout: Bool,
                            canPlaylist: Bool, playlists: [PlaylistInfo], present: Set<String>) -> WindowsSelectionPlan {
        var plan = WindowsSelectionPlan()
        let entries = result.selection
        guard !entries.isEmpty, !displays.isEmpty else { return plan }
        func target(_ entry: WindowsImportResult.SelectionEntry) -> Target? {
            if canPlaylist, let name = entry.playlist, let playlist = playlists.first(where: { $0.isNamed(name) }), playlist.presentCount > 0 {
                return .playlist(name: playlist.name)
            }
            if let key = entry.itemKey, present.contains(key) { return .item(key: key) }
            return nil
        }
        let recommended = result.recommendedSelection.flatMap { entries.indices.contains($0) ? $0 : nil }
            ?? entries.firstIndex { target($0) != nil } ?? 0
        let ordered = ordered(displays)
        var used = Set<Int>()
        let windowsLayout = result.layout ?? 0
        if ordered.count == 1 || windowsLayout == 1 || windowsLayout == 2 {
            // One display, or one wallpaper across every monitor on Windows.
            used.insert(recommended)
            if let wanted = target(entries[recommended]) {
                var display: UInt32? = ordered.count == 1 ? ordered[0].id : nil
                if ordered.count > 1 {
                    let layout: DisplayLayout = windowsLayout == 1 ? .span : .clone
                    if canLayout {
                        if currentLayout != layout.rawValue { plan.layout = layout }
                    } else {
                        plan.notes.append(Text.windowsLayoutNotInAgent(layout))
                        display = nil
                    }
                }
                plan.steps.append(Step(display: display, target: wanted, monitor: entries[recommended].monitor))
            } else {
                plan.notes.append(Text.windowsMonitorNotHere(Text.windowsMonitorName(entries[recommended])))
            }
        } else {
            // A wallpaper per display: monitor N of Windows on the N-th display of this Mac.
            if canLayout, currentLayout != DisplayLayout.separate.rawValue { plan.layout = .separate }
            for (index, display) in ordered.enumerated() {
                var chosen = entries.firstIndex { $0.location == index }
                if chosen == nil, index == 0 { chosen = recommended }
                guard let chosen, !used.contains(chosen) else { continue }
                used.insert(chosen)
                if let wanted = target(entries[chosen]) {
                    plan.steps.append(Step(display: display.id, target: wanted, monitor: entries[chosen].monitor))
                } else {
                    plan.notes.append(Text.windowsMonitorNotHere(Text.windowsMonitorName(entries[chosen])))
                }
            }
        }
        for (index, entry) in entries.enumerated() where !used.contains(index) && (entry.itemKey != nil || entry.playlist != nil) {
            plan.notes.append(Text.windowsMonitorNoDisplay(Text.windowsMonitorName(entry), displays: ordered.count))
        }
        return plan
    }
}
