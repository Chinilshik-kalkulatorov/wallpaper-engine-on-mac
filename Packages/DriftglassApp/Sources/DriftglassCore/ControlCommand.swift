import Foundation
import LibraryKit

// Increment 11, round 3: the command line of the bundle's executable, as Wallpaper Engine's
// `wallpaper64.exe -control …` (help.wallpaperengine.io, "Command Line Controls"; the contract's
// list, docs/02-architecture.md, round 3, «Command line»):
//
//   Driftglass -control pause|play|stop|mute|unmute|nextWallpaper|closeWallpaper
//   Driftglass -control openWallpaper -file <project.json, folder or file> [-preset <name>]
//   Driftglass -control openPlaylist -playlist <name>
//   Driftglass -control openProfile -profile <name>
//   Driftglass -control applyProperties -properties RAW~({"name":value,…})~END
//   Driftglass -control getWallpaper
//   with -monitor N (the main display 0, then the others from left to right) or -location <id>
//   (a display's UUID, its number, or Wallpaper Engine's MonitorN).
//
// The command talks to the running wallpapers (the agent) through the control socket; it starts
// nothing, opens no window and takes no instance lock. Exit codes: 0 done, 1 refused (the reason
// on standard error), 2 the wallpapers do not run, 64 a usage error. Since 1.1.1 `hideIcons` and
// `showIcons` switch the agent's rule `hideIcons`: the wallpaper windows go above the Finder's
// desktop icons, or back behind them. The Finder and its settings are not touched.

public struct ControlCommand: Equatable, Sendable {
    public enum Verb: String, CaseIterable, Sendable {
        case pause, play, stop, mute, unmute, nextWallpaper, closeWallpaper, openWallpaper, openPlaylist, openProfile, applyProperties, getWallpaper
        case hideIcons, showIcons
    }

    public var verb: Verb
    public var file: String?
    public var preset: String?
    public var playlist: String?
    public var profile: String?
    /// The JSON object of `applyProperties`, without `RAW~(` and `)~END`.
    public var properties: String?
    public var monitor: Int?
    public var location: String?

    public init(verb: Verb, file: String? = nil, preset: String? = nil, playlist: String? = nil, profile: String? = nil, properties: String? = nil,
                monitor: Int? = nil, location: String? = nil) {
        self.verb = verb
        self.file = file
        self.preset = preset
        self.playlist = playlist
        self.profile = profile
        self.properties = properties
        self.monitor = monitor
        self.location = location
    }

    public enum Parsed: Equatable, Sendable {
        /// No `-control`: the window application starts as always.
        case none
        case command(ControlCommand)
        /// Exit 64 with this text.
        case usage(String)
    }

    public enum Exit {
        public static let done: Int32 = 0
        public static let refused: Int32 = 1
        public static let notRunning: Int32 = 2
        public static let usage: Int32 = 64
    }

    /// The flags Wallpaper Engine has for playing in a window: not in 1.0.0 (the contract's list).
    static let windowFlags: Set<String> = ["-playinwindow", "-width", "-height", "-x", "-y", "-activate", "-borderless"]

    public static func parse(_ arguments: [String]) -> Parsed {
        guard let start = arguments.firstIndex(where: { $0.lowercased() == "-control" }) else { return .none }
        guard start + 1 < arguments.count else { return .usage(Text.controlUsage(Text.controlNoVerb)) }
        let word = arguments[start + 1]
        guard let verb = Verb.allCases.first(where: { $0.rawValue.lowercased() == word.lowercased() }) else {
            return .usage(Text.controlUsage(Text.controlUnknownVerb(DisplayText.clean(word, limit: 40))))
        }
        var command = ControlCommand(verb: verb)
        var index = start + 2
        while index < arguments.count {
            let flag = arguments[index].lowercased()
            if windowFlags.contains(flag) { return .usage(Text.controlWindowFlag(arguments[index])) }
            guard ["-file", "-preset", "-playlist", "-profile", "-properties", "-monitor", "-location"].contains(flag) else {
                return .usage(Text.controlUsage(Text.controlUnknownFlag(DisplayText.clean(arguments[index], limit: 40))))
            }
            guard index + 1 < arguments.count else { return .usage(Text.controlUsage(Text.controlFlagNeedsValue(flag))) }
            let value = arguments[index + 1]
            switch flag {
            case "-file": command.file = value
            case "-preset": command.preset = value
            case "-playlist": command.playlist = value
            case "-profile": command.profile = value
            case "-properties": command.properties = rawProperties(value)
            case "-monitor":
                guard let number = Int(value), number >= 0 else { return .usage(Text.controlUsage(Text.controlBadMonitor(DisplayText.clean(value, limit: 20)))) }
                command.monitor = number
            default: command.location = value
            }
            index += 2
        }
        if command.monitor != nil, command.location != nil { return .usage(Text.controlUsage(Text.controlMonitorAndLocation)) }
        switch verb {
        case .openWallpaper where command.file == nil: return .usage(Text.controlUsage(Text.controlNeeds("-file")))
        case .openPlaylist where command.playlist == nil: return .usage(Text.controlUsage(Text.controlNeeds("-playlist")))
        case .openProfile where command.profile == nil: return .usage(Text.controlUsage(Text.controlNeeds("-profile")))
        case .applyProperties where command.properties == nil: return .usage(Text.controlUsage(Text.controlNeeds("-properties")))
        case .applyProperties where !isPropertiesObject(command.properties ?? ""):
            // A usage error is 64 whether or not the wallpapers run.
            return .usage(Text.controlUsage(Text.controlPropertiesNotJSON))
        default: break
        }
        if command.preset != nil, verb != .openWallpaper { return .usage(Text.controlUsage(Text.controlUnknownFlag("-preset"))) }
        return .command(command)
    }

    /// The text of `-properties` is a JSON object with at least one value.
    static func isPropertiesObject(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return !object.isEmpty
    }

    /// `RAW~({…})~END` without its delimiters; a plain JSON text is taken as it is.
    static func rawProperties(_ text: String) -> String {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("RAW~("), body.hasSuffix(")~END"), body.count >= 10 {
            body = String(body.dropFirst(5).dropLast(5))
        }
        return body
    }
}

/// What a command printed and how it ends.
public struct ControlOutcome: Equatable, Sendable {
    public var code: Int32
    /// For standard output (`getWallpaper`).
    public var output: String?
    /// For standard error (a refusal, a usage error).
    public var error: String?

    public init(code: Int32, output: String? = nil, error: String? = nil) {
        self.code = code
        self.output = output
        self.error = error
    }
}

/// The launchd side of a `-control` run: it never loads, unloads or starts anything.
public struct CommandLineJobs: AgentJobControlling {
    public init() {}
    public var agentProgram: String { "" }
    public var jobLabel: String { "" }
    public var jobLogPath: String { "" }
    public var loginItemEnabled: Bool { false }
    public func loaded() -> LoadedJob? { nil }
    public func pointsAtCurrentAgent(_ loaded: LoadedJob) -> Bool { false }
    public func ensureRunning() throws -> AgentJobManager.Outcome { throw ControlRunner.Refusal(text: Text.controlStartsNothing) }
    public func stop() throws -> Bool { false }
    public func setLoginItem(_ enabled: Bool) throws { throw ControlRunner.Refusal(text: Text.controlStartsNothing) }
    public func reconcileRestartRule(agentRestartSafe: Bool) throws -> Bool { false }
    public var loginFile: URL { URL(fileURLWithPath: "/dev/null") }
    public func removeJob() throws -> AgentJobManager.Removal { throw ControlRunner.Refusal(text: Text.controlStartsNothing) }
}

/// Carries a `-control` command out against the running agent.
@MainActor
public final class ControlRunner {
    public struct Refusal: Error, Equatable, Sendable {
        public var text: String
    }

    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public func run(_ command: ControlCommand) async -> ControlOutcome {
        // One status: without an answer the wallpapers do not run (exit 2); nothing is started.
        let state: AgentSnapshot
        do {
            let reply = try model.transport.send(.status, timeout: 3)
            guard let answered = reply.state else { return ControlOutcome(code: ControlCommand.Exit.notRunning, error: Text.controlNotRunning) }
            state = answered
            model.agent = .running(answered)
        } catch {
            return ControlOutcome(code: ControlCommand.Exit.notRunning, error: Text.controlNotRunning)
        }
        let display: UInt32?
        switch ControlRunner.display(for: command, in: state) {
        case .success(let found): display = found
        case .failure(let refusal): return ControlOutcome(code: ControlCommand.Exit.refused, error: refusal.text)
        }
        switch command.verb {
        case .pause: return await send(.pause(display: display))
        case .play: return await send(state.can("stop-play") ? .play(display: display) : .resume(display: display))
        case .stop:
            guard state.can("stop-play") else { return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlStopNotInAgent) }
            return await send(.stopPlayback(display: display))
        case .mute: return await send(.mute(display: display, muted: true))
        case .unmute: return await send(.mute(display: display, muted: false))
        case .nextWallpaper: return await send(.next(display: display))
        case .closeWallpaper: return await send(.stop(display: display))
        case .getWallpaper:
            let shown = display.flatMap { id in state.displays.first { $0.id == id } } ?? state.commandLineOrder.first
            return ControlOutcome(code: ControlCommand.Exit.done, output: shown?.wallpaper?.source ?? "")
        case .openWallpaper:
            return await openWallpaper(command, display: display, state: state)
        case .openPlaylist:
            return await openPlaylist(command.playlist ?? "", display: display)
        case .openProfile:
            if !model.automation.loaded { await model.readAutomation() }
            await model.loadProfile(name: command.profile ?? "")
            return outcomeOfMessage()
        case .applyProperties:
            return await applyProperties(command.properties ?? "", display: display, state: state)
        case .hideIcons, .showIcons:
            guard let change = try? AgentRequest.setRules(["hideIcons": .bool(command.verb == .hideIcons)]) else {
                return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlIconsRefused)
            }
            return await send(change)
        }
    }

    /// The display a command names: `-monitor N` (the main display 0, then left to right) or
    /// `-location` (a UUID, a display id, or Wallpaper Engine's MonitorN); nil for every display.
    static func display(for command: ControlCommand, in state: AgentSnapshot) -> Result<UInt32?, Refusal> {
        let ordered = state.commandLineOrder
        if let monitor = command.monitor {
            guard monitor < ordered.count else { return .failure(Refusal(text: Text.controlNoMonitor(monitor, count: ordered.count))) }
            return .success(ordered.count > 1 ? ordered[monitor].id : nil)
        }
        guard let location = command.location?.trimmingCharacters(in: .whitespaces), !location.isEmpty else { return .success(nil) }
        let lowered = location.lowercased()
        if lowered.hasPrefix("monitor"), let number = Int(lowered.dropFirst("monitor".count)), number >= 0, number < ordered.count {
            return .success(ordered.count > 1 ? ordered[number].id : nil)
        }
        if let found = state.displays.first(where: { ($0.uuid ?? "").lowercased() == lowered }) ?? UInt32(location).flatMap({ id in state.displays.first { $0.id == id } }) {
            return .success(state.displays.count > 1 ? found.id : nil)
        }
        return .failure(Refusal(text: Text.controlNoLocation(DisplayText.clean(location, limit: 80))))
    }

    private func send(_ request: AgentRequest) async -> ControlOutcome {
        outcome(await model.request(request))
    }

    private func outcome(_ result: Result<AgentReply, AgentClientError>) -> ControlOutcome {
        switch result {
        case .success(let reply):
            if reply.ok { return ControlOutcome(code: ControlCommand.Exit.done) }
            return ControlOutcome(code: ControlCommand.Exit.refused, error: model.refusalText(reply))
        case .failure(let error):
            return ControlOutcome(code: error.meansNotRunning ? ControlCommand.Exit.notRunning : ControlCommand.Exit.refused, error: error.description)
        }
    }

    /// The model's last message decides: an error is a refusal.
    private func outcomeOfMessage() -> ControlOutcome {
        guard let message = model.message else { return ControlOutcome(code: ControlCommand.Exit.done) }
        return message.isError ? ControlOutcome(code: ControlCommand.Exit.refused, error: message.text) : ControlOutcome(code: ControlCommand.Exit.done, output: nil)
    }

    private func openWallpaper(_ command: ControlCommand, display: UInt32?, state: AgentSnapshot) async -> ControlOutcome {
        var path = URL(fileURLWithPath: command.file ?? "").standardizedFileURL
        // Wallpaper Engine takes the project.json of a wallpaper (or its scene.pkg); the agent takes the folder.
        if ["project.json", "scene.pkg"].contains(path.lastPathComponent.lowercased()) { path.deleteLastPathComponent() }
        guard FileManager.default.fileExists(atPath: path.path) else {
            return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlFileMissing(path.path))
        }
        // A wallpaper of the library comes with what is saved for it (and the preset asked for).
        let folder = path.path
        if case .success(let key?) = await model.library.run({ try $0.key(forFolder: folder) }) {
            if let preset = command.preset, case .success(let names) = await model.library.run({ try $0.presetNames(key: key) }),
               !names.contains(where: { $0.lowercased() == preset.lowercased() }) {
                return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlNoPreset(DisplayText.clean(preset, limit: 80)))
            }
            guard var payload = await model.profileWallpaperPayload(key: key, presetName: command.preset, state: state) else {
                return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlFileNotPlayable(folder))
            }
            if let display { payload["display"] = Int(display) }
            guard let request = try? AgentRequest(name: "set", fields: payload) else {
                return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.requestNotEncodable("set"))
            }
            let result = await model.request(request)
            if case .success(let reply) = result, reply.ok { _ = await model.library.run { try $0.recordApplied(key: key, display: display) } }
            return outcome(result)
        }
        if command.preset != nil { return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlPresetNeedsLibrary) }
        // A folder or a file outside the library: shown as it is, with the sound default.
        guard let request = try? AgentRequest.set(path: folder, display: display, muted: !model.soundDefault.on, properties: [:], allowNetwork: false,
                                                  options: model.soundDefault.requestVolume.map { [OptionName.volume.rawValue: .number($0)] } ?? [:],
                                                  engine: nil) else {
            return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.requestNotEncodable("set"))
        }
        return outcome(await model.request(state.can("options") ? request : AgentRequest.set(path: folder, display: display, muted: !model.soundDefault.on)))
    }

    private func openPlaylist(_ name: String, display: UInt32?) async -> ControlOutcome {
        switch await model.library.run({ try $0.resolvePlaylist(name) }) {
        case .failure:
            return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlNoPlaylist(DisplayText.clean(name, limit: 120)))
        case .success(let resolved):
            let playlist = model.playlistRequest(resolved)
            guard !playlist.items.isEmpty else { return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlPlaylistEmpty(resolved.name)) }
            guard let request = try? AgentRequest.setPlaylist(playlist, display: display) else {
                return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.requestNotEncodable("set-playlist"))
            }
            return outcome(await model.request(request))
        }
    }

    /// `applyProperties`: the values of Wallpaper Engine's flat JSON on the fly (not saved): the
    /// wallpaper's own properties through `set-properties`, playback options (rate, alignment, …)
    /// through `set-options`, on the display named or on every display that shows a wallpaper.
    private func applyProperties(_ text: String, display: UInt32?, state: AgentSnapshot) async -> ControlOutcome {
        guard let data = text.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], !object.isEmpty else {
            return ControlOutcome(code: ControlCommand.Exit.usage, error: Text.controlUsage(Text.controlPropertiesNotJSON))
        }
        let targets = state.displays.filter { ($0.id == display || display == nil) && $0.wallpaper != nil }
        guard !targets.isEmpty else { return ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlNothingShows) }
        var last = ControlOutcome(code: ControlCommand.Exit.done)
        for target in targets {
            let declared = Set(target.wallpaper?.properties.map(\.name) ?? [])
            var properties: [String: PropertyValue] = [:]
            var options: [String: PropertyValue] = [:]
            switch LibraryService.readPreset(text, declared: declared.isEmpty ? nil : declared) {
            case .success(let read):
                properties = read.properties
                options = read.options.requestValues
            case .failure:
                properties = object.compactMapValues { PropertyValue(json: $0) }
            }
            let only = state.displays.count > 1 ? target.id : nil
            if !properties.isEmpty, let request = try? AgentRequest.setProperties(properties, display: only) {
                last = outcome(await model.request(request))
                if last.code != ControlCommand.Exit.done { return last }
            }
            if !options.isEmpty, state.can("options"), let request = try? AgentRequest.setOptions(options, display: only) {
                last = outcome(await model.request(request))
                if last.code != ControlCommand.Exit.done { return last }
            }
            if properties.isEmpty, options.isEmpty { last = ControlOutcome(code: ControlCommand.Exit.refused, error: Text.controlPropertiesNothing) }
        }
        return last
    }
}
