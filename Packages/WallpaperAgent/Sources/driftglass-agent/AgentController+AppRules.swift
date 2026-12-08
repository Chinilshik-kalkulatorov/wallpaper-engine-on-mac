import AgentCore
import AppKit
import Darwin

// Round 3 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 3, «Application
// rules», capability `app-rules`). The pure parts (the rules, the match, what a rule does to the
// playback lists) are in AgentCore (`AppRules.swift`); this file reads the applications from the
// system (`NSWorkspace`, the window server's list, Core Audio's process objects) or from the test
// hook `apps`, and carries out what a rule that loads something asks for. No Accessibility, no
// AppleScript, no event tap: nothing here needs a permission.

/// Test hook `apps`: what a test says of the applications. A test agent reads none of the owner's.
struct TestApps {
    var running: Set<String>?
    var playingAudio: Set<String>?
    /// Per display (key 0: every display).
    var focused: [CGDirectDisplayID: Set<String>] = [:]
    var covered: [CGDirectDisplayID: Set<String>] = [:]
    var fullscreen: [CGDirectDisplayID: Set<String>] = [:]

    func value(_ table: KeyPath<TestApps, [CGDirectDisplayID: Set<String>]>, display: CGDirectDisplayID) -> Set<String> {
        self[keyPath: table][display] ?? self[keyPath: table][0] ?? []
    }
}

/// The request of the owner that changes what shows, for the tasks it runs (`perform`, and the
/// chain of `set` requests, whose tasks inherit it). Nil for everything else.
enum OwnerChoice {
    @TaskLocal static var request: String?
}

/// Which applications play sound, from the process ids Core Audio says run output (probe 4b): a
/// process counts for an application when it is one of the application's own processes, when the
/// system names the application as responsible for it (a browser's web content process), or when
/// its executable lies inside the application's bundle (a helper of an Electron application).
enum ApplicationSound {
    static func playing(named: Set<String>, pids: [Int32]) -> Set<String> {
        guard !named.isEmpty, !pids.isEmpty else { return [] }
        var found: Set<String> = []
        for bundle in named {
            let applications = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
            guard !applications.isEmpty else { continue }
            let own = Set(applications.map(\.processIdentifier))
            let folders = applications.compactMap { $0.bundleURL?.standardizedFileURL.path }.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
            for pid in pids {
                if own.contains(pid) || responsible(for: pid).map(own.contains) == true
                    || executable(of: pid).map({ path in folders.contains { path.hasPrefix($0) } }) == true {
                    found.insert(bundle)
                    break
                }
            }
        }
        return found
    }

    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t

    /// `responsibility_get_pid_responsible_for_pid` of libsystem: the process the system holds
    /// responsible for another (no permission; it reads the process's own attribution). Nil when
    /// the function is not there or names the process itself.
    static func responsible(for pid: Int32) -> Int32? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        let function = unsafeBitCast(symbol, to: ResponsibleFunction.self)
        let answer = function(pid)
        return answer > 0 && answer != pid ? answer : nil
    }

    static func executable(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }
}

extension AgentController {
    /// The bundle identifiers of the applications that run (`NSWorkspace`).
    static func runningApplications() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    // MARK: The request

    /// `set-app-rules`: the rules are replaced, saved and looked at at once.
    func setAppRules(_ new: [AppRule]) -> Failure? {
        appRules = new
        persisted.appRules = new.isEmpty ? nil : new
        save()
        log.write("application rules: " + (new.isEmpty ? "none" : new.enumerated().map { index, rule in
            "\(index): \(rule.app) \(rule.condition.rawValue) -> \(rule.action.rawValue)" + (rule.target.map { " \($0.summary)" } ?? "")
        }.joined(separator: "; ")))
        updateRuleSources()
        evaluatePlaybackRules(reason: "set-app-rules")
        return nil
    }

    // MARK: The rule that holds

    /// Called by every evaluation with the rule that holds now (nil: none). A change is logged;
    /// a loading rule that begins to hold loads its target, and one that ends gives back what
    /// showed before it.
    func appRuleMatched(_ match: AppRuleMatch?, reason: String) {
        let before = appRuleMatch
        appRuleMatch = match
        if let match, let before, before.identity == match.identity {
            // The same rule: only where it holds may have changed. A loading rule that begins to
            // hold on another display loads its target there too, under the same put-aside hold
            // (review of round 3). A display it no longer holds on keeps the target until the
            // rule ends and gives everything back.
            activeAppRule?.holdsOn = match.holdsOn
            activeAppRule?.appliesTo = match.appliesTo
            let added = match.appliesTo.filter { !before.appliesTo.contains($0) }
            if match.rule.action.loads, !added.isEmpty { loadOnAddedDisplays(match, added) }
            return
        }
        // Nothing held before and nothing holds now: only a loading rule that held when the agent
        // ended (its saved state put aside on disk) has something to give back.
        guard before != nil || match != nil else {
            if persisted.appRuleHold != nil { endLoadingRule() }
            return
        }
        if let match {
            activeAppRule = ActiveAppRuleState(match: match, since: Date().timeIntervalSince1970)
            log.write("application rule \(match.index) holds (\(reason)): \(match.rule.app) \(match.rule.condition.rawValue) -> \(match.rule.action.rawValue)"
                + (match.rule.target.map { " \($0.summary)" } ?? "") + " on display(s) \(match.appliesTo.map(String.init).joined(separator: ", "))")
        } else {
            activeAppRule = nil
            log.write("application rules: none holds any more (\(reason))")
        }
        if let match, match.rule.action.loads {
            beginLoadingRule(match)
        } else if persisted.appRuleHold != nil {
            endLoadingRule()
        }
    }

    /// The end of `start`: a loading rule that began to hold while the agent started loads its
    /// target now, behind the restore of the start.
    func loadDeferredRule() {
        let displays = deferredRuleDisplays
        deferredRuleDisplays = []
        guard let match = deferredRuleLoad else {
            // A rule that held when the agent ended and began to hold on more displays meanwhile.
            if let current = appRuleMatch, current.rule.action.loads {
                let added = displays.filter(current.appliesTo.contains)
                if !added.isEmpty { loadOnAddedDisplays(current, added) }
            }
            return
        }
        deferredRuleLoad = nil
        guard appRuleMatch?.identity == match.identity else { return }
        beginLoadingRule(match)
    }

    /// A loading rule that holds began to hold on more displays: its target is loaded on them.
    /// A profile is loaded on every display already; only a wallpaper or a playlist is loaded again.
    func loadOnAddedDisplays(_ match: AppRuleMatch, _ added: [UInt32]) {
        guard let target = match.rule.target else { return }
        switch target {
        case .profile, .profileNamed: return
        case .wallpaper, .playlist, .playlistNamed: break
        }
        if startingUp {
            if deferredRuleLoad != nil {
                // The whole target is loaded at the end of the start, on every display it applies to then.
                deferredRuleLoad = match
            } else {
                deferredRuleDisplays.append(contentsOf: added.filter { !deferredRuleDisplays.contains($0) })
            }
            return
        }
        guard persisted.appRuleHold != nil else { return }
        let identity = match.identity
        log.write("application rule \(match.index): it holds on display(s) \(added.map(String.init).joined(separator: ", ")) too; its target is loaded there")
        Task { @MainActor in
            let failure = await OwnerChoice.$request.withValue(nil) {
                await self.load(target, on: added, everyDisplay: false)
            }
            guard self.appRuleMatch?.identity == identity else { return }
            if let failure {
                self.activeAppRule?.error = failure.message
                self.log.write("application rule \(match.index): its target could not be shown on display(s) "
                    + "\(added.map(String.init).joined(separator: ", ")): \(failure.message)")
            }
        }
    }

    /// A loading rule begins to hold: what is saved now is put aside (once, also when one loading
    /// rule follows another) and the target is shown. At the start of the agent, a rule that held
    /// when it ended and holds again shows what is saved already (its target).
    func beginLoadingRule(_ match: AppRuleMatch) {
        if startingUp {
            if let hold = persisted.appRuleHold, hold.identity == match.identity {
                activeAppRule?.loaded = true
                activeAppRule?.restoresAtEnd = hold.restores
                log.write("application rule \(match.index): its target shows already (it held when the agent ended)")
                return
            }
            // The start shows what is saved first; the target is loaded after that, in the chain
            // of `set` requests behind it (`start` calls this again when it is done).
            deferredRuleLoad = match
            return
        }
        if var hold = persisted.appRuleHold {
            hold.identity = match.identity
            persisted.appRuleHold = hold
        } else {
            persisted.appRuleHold = AppRuleHold(identity: match.identity, saved: makeSnapshot())
        }
        save()
        activeAppRule?.restoresAtEnd = persisted.appRuleHold?.restores
        guard let target = match.rule.target else { return }
        let identity = match.identity
        Task { @MainActor in
            let failure = await self.load(target, on: match.appliesTo, everyDisplay: !match.rule.condition.perDisplay)
            // The rule may have ended meanwhile.
            guard self.appRuleMatch?.identity == identity else { return }
            self.activeAppRule?.loaded = failure == nil
            self.activeAppRule?.error = failure?.message
            if let failure { self.log.write("application rule \(match.index): its target could not be shown: \(failure.message)") }
        }
    }

    /// No loading rule holds any more: what was put aside comes back, unless the owner chose
    /// something himself meanwhile. At the start of the agent this happens before the saved
    /// state is shown, so the start shows what was put aside.
    private func endLoadingRule() {
        guard let hold = persisted.appRuleHold else { return }
        persisted.appRuleHold = nil
        save()
        guard hold.restores else {
            log.write("application rules: the owner chose what shows while the loading rule held; it stays")
            return
        }
        if startingUp {
            persisted.apply(hold.saved)
            let before = layout
            layout = persisted.layout ?? .separate
            save()
            // The sessions of the start were made for the layout the rule's target had.
            if layout != before { reconcileScreens(reason: "start") }
            log.write("application rules: what showed before the loading rule comes back at this start")
            return
        }
        log.write("application rules: what showed before the loading rule comes back")
        let tickets = Tickets(uniqueKeysWithValues: sessions.values.map { ($0.displayID, $0.ticket(userRequest: false)) })
        // A request of the owner that waits in the chain ahead of the give-back and changes what
        // shows is his choice made while the rule held: it stays.
        let choices = ownerChoices
        Task { @MainActor in
            let failure = await OwnerChoice.$request.withValue(nil) {
                await self.serialized(tickets: tickets) {
                    guard self.ownerChoices == choices else {
                        self.log.write("application rules: the owner chose what shows as the loading rule ended; it stays")
                        return nil
                    }
                    return await self.showSnapshot(hold.saved, why: "the application rule that loaded another wallpaper ended")
                }
            }
            if let failure { self.log.write("application rules: what showed before could not all be shown again: \(failure.message)") }
        }
    }

    /// A request of the owner changed what shows. While a loading rule holds, his choice stays
    /// when the rule ends.
    func noteOwnerChoice(_ request: String) {
        ownerChoices &+= 1
        guard var hold = persisted.appRuleHold, hold.restores else { return }
        hold.restores = false
        persisted.appRuleHold = hold
        save()
        activeAppRule?.restoresAtEnd = false
        log.write("application rules: \(request) of the owner while a loading rule holds; what he chooses stays when it ends")
    }

    // MARK: Loading

    /// Shows what a loading rule or a hot key names: a wallpaper or a playlist on `displays`
    /// (every display when `everyDisplay`, or when they are all the displays there are), a
    /// profile on all of them.
    func load(_ target: LoadTarget, on displays: [UInt32], everyDisplay: Bool, origin: RequestOrigin = .appRule) async -> Failure? {
        let all = everyDisplay || Set(displays) == Set(sessions.values.flatMap { session in
            session.spanned ? session.panes.map(\.id) : [session.displayID]
        })
        let chosen: [UInt32?] = all ? [nil] : displays.map { Optional($0) }
        switch target {
        case .wallpaper(let item):
            var failures: [Failure] = []
            for display in chosen {
                if let failure = await perform(.set(path: item.path, display: display, muted: item.muted, properties: item.properties,
                                                    allowNetwork: item.allowNetwork, engine: item.engine, options: item.options,
                                                    presetRoot: item.presetRoot), origin: origin) {
                    failures.append(failure)
                }
            }
            return Failure.joined(failures)
        case .playlistNamed(let name):
            guard let spec = catalogueReader.refresh().playlist(named: name) else {
                return Failure(.notFound, "no saved playlist is named \"\(name)\" (the catalogue file lists the saved playlists)")
            }
            return await load(.playlist(spec), on: displays, everyDisplay: everyDisplay, origin: origin)
        case .playlist(let spec):
            var failures: [Failure] = []
            for display in chosen {
                if let failure = await perform(.setPlaylist(playlist: spec, display: display), origin: origin) { failures.append(failure) }
            }
            return Failure.joined(failures)
        case .profileNamed(let name):
            return await perform(.profile(action: .load, name: name, profile: nil), origin: origin)
        case .profile(let profile):
            return await perform(.profile(action: .load, name: nil, profile: profile), origin: origin)
        }
    }

    // MARK: Test hook

    /// `apps`: `running`, `playingAudio`, `focused`, `covered`, `fullscreen`, each a list of
    /// bundle identifiers separated by commas ("" for none); the last three for the display
    /// `display`, or for every display. What is not given stays as it was.
    func testHookApps(_ values: [String: ControlValue], display: CGDirectDisplayID?) -> Failure? {
        var lists: [String: Set<String>] = [:]
        for name in ["running", "playingAudio", "focused", "covered", "fullscreen"] {
            switch values[name] {
            case nil: continue
            case .string(let text)?:
                lists[name] = Set(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            default:
                return Failure(.badRequest, "\"\(name)\" takes bundle identifiers separated by commas")
            }
        }
        if let running = lists["running"] { testApps.running = running }
        if let playing = lists["playingAudio"] { testApps.playingAudio = playing }
        let key = display ?? 0
        if let focused = lists["focused"] {
            if display == nil { testApps.focused = [:] }
            testApps.focused[key] = focused
        }
        if let covered = lists["covered"] {
            if display == nil { testApps.covered = [:] }
            testApps.covered[key] = covered
        }
        if let fullscreen = lists["fullscreen"] {
            if display == nil { testApps.fullscreen = [:] }
            testApps.fullscreen[key] = fullscreen
        }
        evaluatePlaybackRules(reason: "test hook")
        return nil
    }
}
