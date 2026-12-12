import Foundation

public struct UsageError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Launch options of `driftglass-agent`.
public struct AgentOptions: Equatable, Sendable {
    public var level: WindowLevelChoice = .proven
    public var runtimeDirectory: String?
    /// Restore the last wallpaper at start.
    public var restore = true
    public var statusItem = true
    /// Also print log lines to standard error.
    public var verbose = false
    public var showHelp = false
    public var showVersion = false
    /// Maintenance run: remove the web data stores this run-time directory created, then exit.
    public var removeWebData = false
    /// Seconds a scene is held without a picture before its host is ended (`--scene-idle`).
    public var sceneIdleSeconds: TimeInterval?

    public init() {}

    /// Environment variable that selects the window level when `--level` is not given.
    public static let levelVariable = "DRIFTGLASS_LEVEL"

    public static let usage = """
    usage: driftglass-agent [options]

    The Driftglass wallpaper agent: one desktop-level window per display, video, web and scene
    wallpapers, and a control socket for driftglassctl. It has no Dock icon; quit it from its menu-bar item, with
    `driftglassctl quit`, or with SIGTERM.

    options:
      --level <name>        window level: \(WindowLevelChoice.argumentList) (default: \(WindowLevelChoice.proven.rawValue))
      --runtime-dir <path>  run-time directory (default: ~/Library/Application Support/Driftglass)
      --no-restore          do not restore the last wallpaper at start
      --no-status-item      do not add the menu-bar item
      --verbose             also print log lines to standard error
      --remove-web-data     do not start: remove the storage of every web wallpaper this run-time
                            directory has shown (WebKit keeps it outside the directory), then exit
      --scene-idle <s>      seconds a scene wallpaper is held unseen before its host process is
                            ended to free its memory (default: \(Int(SceneEngines.defaultIdleSeconds)), from \(SceneEngines.minimumIdleSeconds) to \(Int(SceneEngines.maximumIdleSeconds));
                            also \(SceneEngines.idleVariable))
      --version, --help

    Environment: \(SceneEngines.memoryVariable) is the most memory a scene host process may use, in
    megabytes (default: \(SceneEngines.defaultMemoryLimitBytes / 1_048_576)); a host above it is ended and the wallpaper fails with that reason.

    Exit status: 0 after a requested stop (the quit request, SIGTERM, SIGINT) and when another
    agent is already running; 1 for a failure; 64 for a usage error. With --remove-web-data: 0
    only when every recorded store was removed; 1 when one was not or the index cannot be read;
    75 when another agent uses the run-time directory; 143 or 130 after SIGTERM or SIGINT.
    """

    public static func parse(_ arguments: [String], environment: [String: String] = [:]) throws -> AgentOptions {
        var options = AgentOptions()
        var levelGiven = false
        var index = 0
        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw UsageError("\(flag) needs a value") }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--level":
                let name = try value(for: argument)
                guard let level = WindowLevelChoice(argument: name) else {
                    throw UsageError("unknown level \"\(name)\" (known: \(WindowLevelChoice.argumentList))")
                }
                options.level = level
                levelGiven = true
            case "--runtime-dir":
                let path = try value(for: argument)
                guard path.hasPrefix("/") else { throw UsageError("--runtime-dir needs an absolute path") }
                options.runtimeDirectory = path
            case "--no-restore":
                options.restore = false
            case "--no-status-item":
                options.statusItem = false
            case "--verbose":
                options.verbose = true
            case "--remove-web-data":
                options.removeWebData = true
            case "--scene-idle":
                let text = try value(for: argument)
                guard let seconds = TimeInterval(text), SceneEngines.isAcceptableIdle(seconds) else {
                    throw SceneEngines.idleRefusal("--scene-idle", text)
                }
                options.sceneIdleSeconds = seconds
            case "--help", "-h":
                options.showHelp = true
            case "--version":
                options.showVersion = true
            default:
                throw UsageError("unknown argument \"\(argument)\"")
            }
            index += 1
        }
        if !levelGiven, let name = environment[levelVariable], !name.isEmpty {
            guard let level = WindowLevelChoice(argument: name) else {
                throw UsageError("\(levelVariable) names an unknown level \"\(name)\" (known: \(WindowLevelChoice.argumentList))")
            }
            options.level = level
        }
        return options
    }

    public func runtimePaths(environment: [String: String]) -> RuntimePaths {
        if let runtimeDirectory {
            return RuntimePaths(directory: URL(fileURLWithPath: runtimeDirectory, isDirectory: true).standardizedFileURL,
                                isDefaultLocation: false)
        }
        return RuntimePaths.resolve(environment: environment)
    }
}

/// A parsed `driftglassctl` invocation.
public struct ClientInvocation: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case request(ControlRequest)
        /// Ask the running agent to exit (SIGTERM to the pid it reports).
        case quit
        /// Print the window stack around the desktop levels (diagnostic for the level experiment).
        case windows(all: Bool, offScreen: Bool)
        /// Print what the running agent says it can do.
        case capabilities
        /// Print the scene engines the running agent knows, in order of preference.
        case engines
        /// Print the rules and the power state.
        case rules
        /// Print the screensaver's settings and state in words.
        case screensaver
        /// Print the layout and the displays with their frames (increment 7).
        case layout
        /// Round 3 of 1.0.0: print the application rules and the one that holds; the hot keys;
        /// the profiles.
        case appRules
        case hotkeys
        case profiles
        case help
        case version
    }

    public var action: Action
    public var rawJSON = false
    public var socketPath: String?
    public var timeout: TimeInterval?

    public static let usage = """
    usage: driftglassctl [--json] [--socket <path>] [--timeout <seconds>] <command>

    commands:
      set <path> [--display <id>] [--sound]   show an item folder or a media file as wallpaper
          [--property <name>=<value>]...      with these values for its user properties
          [--allow-network]                   and, for a web wallpaper, with network access
          [--engine <name>|auto]              a scene with this engine only, or (the default) with the
                                              first engine of the agent's order that can show it
          [--option <name>=<value>]...        with these playback options (below)
          [--preset-root <folder>]            and, for a web wallpaper, with the files/ of this preset
                                              folder served behind the item's own files
          [--transition none|fade]            fade from the wallpaper that shows («Выцветание»)
          [--transition-seconds <s>]          over this many seconds (0.2 to 5; 1 by default)
          [--reset-storage]                   and, for a web wallpaper, empty its own web storage first
      reset-web-storage <path>                empty the own web storage of a web wallpaper (a display that
                                              shows it loads the page again)
      snapshot take|restore|drop              keep what every display shows now (one slot); put it back
                                              the way a start restores; forget it
      set-properties <name>=<value>...        change user properties of the wallpaper that is shown
          [--display <id>]
      set-options <name>=<value>...           change playback options of the wallpaper that is shown
          [--display <id>]
      set-playlist <path>... --name <text>    play these wallpapers as a playlist (each item's key is its path)
          [--order sequence|shuffle] [--mode timer|daily|manual|logon|daytime|weekday] [--interval <s>]
          [--times HH:MM,...] [--transition none|fade] [--transition-seconds <s>] [--start <index>]
          [--change-on-video-end] [--change-while-paused] [--begin-first] [--intro] [--week-start 0..6]
          [--display <id>]                    (an item's dayEnd of the mode daytime: only with --file)
          [--sound] [--engine <name>] [--option <name>=<value>]...   for every item
      set-playlist --file <playlist.json>     the "playlist" object of the request, from a file
          [--display <id>]
      next | previous [--display <id>]        the next or previous wallpaper of the playlist, at once
      set-rules <name>=<value>...             change rules: onBattery=keep|pause|stop lowPowerMode=keep|pause|stop
                                              fps=10..120 sceneScale=0.5..1
                                              clicks=true|false (clicks on the desktop go to the wallpaper)
                                              audio=on|off (wallpapers that react to sound get it)
                                              whenFocused=run|mute|pause
                                              whenCovered=run|mute|pause-picture|pause|stop
                                              whenFullscreen=run|mute|pause-picture|pause|stop
                                              (pause-picture: the picture pauses, the sound plays on)
                                              whenOtherAudio=run|mute|pause
                                              whenDisplayAsleep=pause|stop audioOutput=true|false
                                              audioGain=0..200 audioThreshold=0..10 safeMode=true|false
                                              msaa=none|x2|x4|x8 postprocessing=disabled|enabled|ultra
                                              shadows|volumetrics=disabled|low|medium|high|ultra
                                              reflection=true|false textureResolution=full|half
                                              (pauseWhenCovered=true|false: the old name of whenCovered)
                                              (<name>=null: back to the default)
      audio-permission                        the audio helper asks for the permission to record system
                                              audio (the system prompt; only the owner's own agent does it)
      rules                                   print the rules, the power state and what became of clicks
      set-screensaver <name>=<value>...       change the screensaver: enabled=true|false idleMinutes=1..120
                                              respectMedia=true|false (not while a video plays)
                                              source=current (each display's own wallpaper) or
                                              source=<path> (one wallpaper on every display; with --sound,
                                              --engine, --option, --property, --allow-network for it)
                                              (<name>=null: back to the default)
          [--for-display <uuid>]              source=... for this display only («Настраивается отдельно»);
                                              source=null gives it the common source again
      screensaver [start|stop]                print the screensaver's state; show it now, or end it
      set-app-rules --file <rules.json>       replace the application rules: a JSON array of
                                              {app, name, condition, action, target} (an empty array removes them)
      app-rules                               print the application rules and the one that holds now
      set-hotkeys --file <hotkeys.json>       replace the hot keys: a JSON array of
                                              {action, keyCode, modifiers, value, display, title}
      hotkeys                                 print the hot keys and whether each is registered
      profile save|load|delete <name>         keep what shows now as a profile; show a profile; forget one
      profile load --file <profile.json>      show the profile the file holds
      profiles                                print the profiles that can be loaded by name
      layout                                  print the layout and the displays (frame, pixels, main, built-in)
      set-layout separate|clone|span          each display its own wallpaper; one wallpaper on every display;
                                              one wallpaper stretched across all displays (web pages are not
                                              stretched: each display shows the page at its own size)
      test-displays <n>                       test agents only (DRIFTGLASS_TEST_SPLIT_DISPLAY): split the
                                              display into n (1 to 4) parts now
      engines                                 print the scene engines the agent knows, in its order
      mute | unmute [--display <id>]          switch the wallpaper's own sound off or on
      pause [--display <id>]                  hold playback
      resume [--display <id>]                 continue playback
      stop [--display <id>]                   remove the wallpaper (the system wallpaper shows again)
      stop-playback [--display <id>]          stop playback and unload the wallpaper; it stays chosen
      play [--display <id>]                   play again (after stop-playback or pause)
      restore                                 show the saved wallpapers after a start that skipped them
      status                                  print the agent state
      capabilities                            print what the running agent can do, one name per line
      quit                                    ask the agent to exit
      windows [--all] [--off-screen]          list on-screen windows near the desktop levels, front to back;
                                              --off-screen adds the windows of other Spaces (unordered)

    A property value is read as JSON when it is true, false, a number or a quoted string, and as
    plain text otherwise: speed=2.5  showgrid=false  color="0.2 0.4 1"  label=hello  label='"42"'
    (a colour is "r g b" with numbers from 0 to 1). The declared properties are in `status`.

    Playback options: volume=0..1  rate=0.1..4  scaling=fill|fit|stretch|center|free
    background="r g b" (the bars of fit, center and free)  flip=true|false  fps=10..120
    position=0..100 (where the picture sits along the side that is cropped or has bars)
    panX=0..100 panY=0..100 zoom=10..1000 (the place and the size in percent, with scaling=free)
    audio=true|false (false: the wallpaper gets silence instead of the captured sound)
    color=true|false brightness|contrast|saturation|hue=0..100 filter=<name> filterStrength=0..100
    parallax=true|false  (<name>=null: back to the default)
    `status` shows for each of them whether a change is live, loads the wallpaper again or does
    nothing for the wallpaper that is shown.

    --json prints the agent's reply line unchanged. A failure is printed as "error [code]: text".
    Exit status: 0 ok, 1 the agent reported an error, 2 the agent is not running or did not
    answer, 64 usage error.
    """

    /// `currentDirectory` is used to make the path of `set` absolute: the agent has its own.
    public static func parse(_ arguments: [String], currentDirectory: String, home: String) throws -> ClientInvocation {
        var rawJSON = false
        var socketPath: String?
        var timeout: TimeInterval?
        var display: UInt32?
        var sound = false
        var allowNetwork = false
        var presetRoot: String?
        var properties: [String: ControlValue] = [:]
        var propertyFlagUsed = false
        var engine: String?
        var optionObject: [String: Any] = [:]
        var optionFlagUsed = false
        var all = false
        var offScreen = false
        var playlistFields: [String: Any] = [:]
        var playlistFile: String?
        var resetStorage = false
        var forDisplay: String?
        var positional: [String] = []
        var index = 0
        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw UsageError("\(flag) needs a value") }
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--json": rawJSON = true
            case "--socket": socketPath = try value(for: argument)
            case "--timeout":
                let text = try value(for: argument)
                guard let seconds = TimeInterval(text), seconds.isFinite, seconds > 0 else {
                    throw UsageError("--timeout needs a positive number of seconds")
                }
                timeout = min(seconds, maximumTimeout)
            case "--display":
                let text = try value(for: argument)
                guard let id = UInt32(text) else { throw UsageError("--display needs a display id (a non-negative integer)") }
                display = id
            case "--sound": sound = true
            case "--allow-network": allowNetwork = true
            case "--preset-root":
                presetRoot = absolutePath(try value(for: argument), currentDirectory: currentDirectory, home: home)
            case "--property":
                let assignment = try propertyAssignment(try value(for: argument))
                guard properties[assignment.name] == nil else { throw UsageError("property \"\(assignment.name)\" is given twice") }
                properties[assignment.name] = assignment.value
                propertyFlagUsed = true
            case "--engine":
                let name = try value(for: argument).lowercased()
                guard !name.isEmpty else { throw UsageError("--engine needs the name of a scene engine or \"auto\"") }
                engine = name
            case "--option":
                let assignment = try optionAssignment(try value(for: argument))
                guard optionObject[assignment.name] == nil else { throw UsageError("option \"\(assignment.name)\" is given twice") }
                optionObject[assignment.name] = assignment.value
                optionFlagUsed = true
            case "--change-on-video-end": playlistFields["changeOnVideoEnd"] = true
            case "--change-while-paused": playlistFields["changeWhilePaused"] = true
            case "--begin-first": playlistFields["beginFirst"] = true
            case "--intro": playlistFields["intro"] = true
            case "--week-start":
                let text = try value(for: argument)
                guard let number = Int(text) else { throw UsageError("--week-start needs a day from 0 (Monday) to 6 (Sunday)") }
                playlistFields["weekStart"] = number
            case "--name": playlistFields["name"] = try value(for: argument)
            case "--order": playlistFields["order"] = try value(for: argument)
            case "--mode": playlistFields["mode"] = try value(for: argument)
            case "--transition": playlistFields["transition"] = try value(for: argument)
            case "--interval", "--transition-seconds", "--start":
                let text = try value(for: argument)
                guard let number = Double(text) else { throw UsageError("\(argument) needs a number") }
                let key = argument == "--interval" ? "interval" : argument == "--start" ? "start" : "transitionSeconds"
                playlistFields[key] = number
            case "--times":
                playlistFields["times"] = try value(for: argument).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            case "--file": playlistFile = try value(for: argument)
            case "--reset-storage": resetStorage = true
            case "--for-display": forDisplay = try value(for: argument)
            case "--all": all = true
            case "--off-screen": offScreen = true
            case "--help", "-h": positional.insert("help", at: 0)
            case "--version": positional.insert("version", at: 0)
            default:
                if argument.hasPrefix("--") { throw UsageError("unknown option \"\(argument)\"") }
                positional.append(argument)
            }
            index += 1
        }
        guard let command = positional.first else { throw UsageError("missing command") }
        let rest = Array(positional.dropFirst())
        func noMore(_ allowed: Int = 0) throws {
            guard rest.count <= allowed else { throw UsageError("unexpected argument \"\(rest[allowed])\"") }
        }
        let action: Action
        switch command {
        case "help":
            action = .help
        case "version":
            action = .version
        case "set":
            guard let path = rest.first else { throw UsageError("set needs a path") }
            try noMore(1)
            // The transition of a `set` (round 3): the two playlist flags, read the agent's way.
            var transitionFields: [String: Any] = [:]
            for key in ["transition", "transitionSeconds"] {
                if let value = playlistFields.removeValue(forKey: key) { transitionFields[key] = value }
            }
            let fade: Double?
            switch ControlRequest.transition(from: transitionFields) {
            case .success(let seconds): fade = seconds
            case .failure(let error): throw UsageError(error.message)
            }
            action = .request(.set(path: absolutePath(path, currentDirectory: currentDirectory, home: home),
                                   display: display, muted: !sound, properties: properties, allowNetwork: allowNetwork,
                                   engine: engine ?? SceneEngines.automatic, options: try options(from: optionObject),
                                   presetRoot: presetRoot, fade: fade, resetStorage: resetStorage))
        case "reset-web-storage":
            guard let path = rest.first else { throw UsageError("reset-web-storage needs the path of a web wallpaper") }
            try noMore(1)
            action = .request(.resetWebStorage(path: absolutePath(path, currentDirectory: currentDirectory, home: home)))
        case "set-app-rules", "set-hotkeys":
            try noMore()
            guard let file = playlistFile else { throw UsageError("\(command) needs --file <file.json>") }
            let path = absolutePath(file, currentDirectory: currentDirectory, home: home)
            guard let data = FileManager.default.contents(atPath: path),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else {
                throw UsageError("\(path) does not hold JSON")
            }
            playlistFile = nil
            if command == "set-app-rules" {
                let list = (parsed as? [String: Any])?["rules"] ?? parsed
                switch AppRule.parseList(list) {
                case .success(let rules): action = .request(.setAppRules(rules: rules))
                case .failure(let failure): throw UsageError(failure.message)
                }
            } else {
                let list = (parsed as? [String: Any])?["hotkeys"] ?? parsed
                switch HotkeySpec.parseList(list) {
                case .success(let hotkeys): action = .request(.setHotkeys(hotkeys: hotkeys))
                case .failure(let failure): throw UsageError(failure.message)
                }
            }
        case "app-rules":
            try noMore()
            action = .appRules
        case "hotkeys":
            try noMore()
            action = .hotkeys
        case "profiles":
            try noMore()
            action = .profiles
        case "profile":
            guard let word = rest.first, let chosen = ProfileAction(rawValue: word) else {
                throw UsageError("profile takes save, load or delete")
            }
            if let file = playlistFile {
                guard chosen == .load, rest.count == 1 else { throw UsageError("profile --file only applies to profile load, without a name") }
                let path = absolutePath(file, currentDirectory: currentDirectory, home: home)
                guard let data = FileManager.default.contents(atPath: path), let parsed = try? JSONSerialization.jsonObject(with: data) else {
                    throw UsageError("\(path) does not hold JSON")
                }
                playlistFile = nil
                switch ProfileSpec.parse((parsed as? [String: Any])?["profile"] ?? parsed) {
                case .success(let profile): action = .request(.profile(action: .load, name: nil, profile: profile))
                case .failure(let failure): throw UsageError(failure.message)
                }
            } else {
                guard rest.count == 2 else { throw UsageError("profile \(word) needs a name") }
                if let problem = ProfileSpec.nameProblem(rest[1]) { throw UsageError(problem) }
                action = .request(.profile(action: chosen, name: rest[1], profile: nil))
            }
        case "snapshot":
            guard let word = rest.first else { throw UsageError("snapshot needs take, restore or drop") }
            try noMore(1)
            guard let chosen = SnapshotAction(rawValue: word) else {
                throw UsageError("snapshot takes take, restore or drop, not \"\(word)\"")
            }
            action = .request(.snapshot(action: chosen))
        case "set-options":
            guard !optionFlagUsed else { throw UsageError("set-options takes its values as arguments, without --option") }
            for text in rest {
                let assignment = try optionAssignment(text)
                guard optionObject[assignment.name] == nil else { throw UsageError("option \"\(assignment.name)\" is given twice") }
                optionObject[assignment.name] = assignment.value
            }
            guard !optionObject.isEmpty else { throw UsageError("set-options needs at least one <name>=<value>") }
            action = .request(.setOptions(options: try options(from: optionObject), display: display))
        case "engines":
            try noMore()
            action = .engines
        case "rules":
            try noMore()
            action = .rules
        case "next", "previous":
            try noMore()
            action = .request(command == "next" ? .next(display: display) : .previous(display: display))
        case "set-rules":
            var object: [String: Any] = [:]
            for text in rest {
                let assignment = try optionAssignment(text)
                guard object[assignment.name] == nil else { throw UsageError("rule \"\(assignment.name)\" is given twice") }
                object[assignment.name] = assignment.value
            }
            guard !object.isEmpty else { throw UsageError("set-rules needs at least one <name>=<value>") }
            switch RuleChanges.parse(object) {
            case .success(let changes): action = .request(.setRules(rules: changes))
            case .failure(let failure): throw UsageError(failure.message)
            }
        case "set-screensaver":
            var object: [String: Any] = [:]
            for text in rest {
                let assignment = try optionAssignment(text)
                guard object[assignment.name] == nil else { throw UsageError("setting \"\(assignment.name)\" is given twice") }
                object[assignment.name] = assignment.value
            }
            guard !object.isEmpty else { throw UsageError("set-screensaver needs at least one <name>=<value>") }
            let itemFlags = sound || engine != nil || optionFlagUsed || propertyFlagUsed || allowNetwork || presetRoot != nil
            if forDisplay != nil, object["source"] == nil { throw UsageError("--for-display of set-screensaver needs source=...") }
            if let path = object["source"] as? String, path != ScreensaverSource.currentName {
                var item: [String: Any] = ["path": absolutePath(path, currentDirectory: currentDirectory, home: home), "muted": !sound]
                if let engine { item["engine"] = engine }
                if !optionObject.isEmpty { item["options"] = optionObject }
                if !properties.isEmpty { item["properties"] = properties.mapValues(\.jsonObject) }
                if allowNetwork { item["allowNetwork"] = true }
                if let presetRoot { item["presetRoot"] = presetRoot }
                object["source"] = item
            } else if itemFlags {
                throw UsageError("--sound, --engine, --option, --property and --allow-network of set-screensaver need source=<path>")
            }
            if let uuid = forDisplay, let source = object.removeValue(forKey: "source") {
                // Round 3: the source of one display.
                object["displays"] = [uuid: source]
            }
            switch ScreensaverChanges.parse(object) {
            case .success(let changes): action = .request(.setScreensaver(screensaver: changes))
            case .failure(let failure): throw UsageError(failure.message)
            }
        case "screensaver":
            guard let word = rest.first else {
                action = .screensaver
                break
            }
            try noMore(1)
            guard let chosen = ScreensaverAction(rawValue: word) else {
                throw UsageError("screensaver takes start or stop, not \"\(word)\"")
            }
            action = .request(.screensaver(action: chosen))
        case "layout":
            try noMore()
            action = .layout
        case "set-layout":
            guard let word = rest.first else { throw UsageError("set-layout needs separate, clone or span") }
            try noMore(1)
            guard let layout = DisplayLayout(rawValue: word) else {
                throw UsageError("set-layout takes separate, clone or span, not \"\(word)\"")
            }
            action = .request(.setLayout(layout: layout))
        case "test-displays":
            guard let word = rest.first else { throw UsageError("test-displays needs a number of displays") }
            try noMore(1)
            guard let count = Int(word), SplitDisplays.requestRange.contains(count) else {
                throw UsageError("test-displays takes a number from \(SplitDisplays.requestRange.lowerBound) to \(SplitDisplays.requestRange.upperBound), not \"\(word)\"")
            }
            action = .request(.testDisplays(count: count))
        case "set-playlist":
            var object: [String: Any]
            if let playlistFile {
                guard rest.isEmpty, playlistFields.isEmpty, !sound, engine == nil, !optionFlagUsed else {
                    throw UsageError("set-playlist --file takes everything from the file (and --display)")
                }
                let path = absolutePath(playlistFile, currentDirectory: currentDirectory, home: home)
                guard let data = FileManager.default.contents(atPath: path),
                      let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw UsageError("\(path) does not hold a JSON object")
                }
                object = parsed
            } else {
                guard !rest.isEmpty else { throw UsageError("set-playlist needs at least one path (or --file)") }
                guard playlistFields["name"] != nil else { throw UsageError("set-playlist needs --name") }
                object = playlistFields
                object["items"] = rest.map { path -> [String: Any] in
                    let absolute = absolutePath(path, currentDirectory: currentDirectory, home: home)
                    var item: [String: Any] = ["key": absolute, "path": absolute, "muted": !sound]
                    if let engine { item["engine"] = engine }
                    if !optionObject.isEmpty { item["options"] = optionObject }
                    return item
                }
            }
            switch PlaylistSpec.parse(object) {
            case .success(let spec): action = .request(.setPlaylist(playlist: spec, display: display))
            case .failure(let failure): throw UsageError(failure.message)
            }
        case "set-properties":
            guard !propertyFlagUsed else { throw UsageError("set-properties takes its values as arguments, without --property") }
            for text in rest {
                let assignment = try propertyAssignment(text)
                guard properties[assignment.name] == nil else { throw UsageError("property \"\(assignment.name)\" is given twice") }
                properties[assignment.name] = assignment.value
            }
            guard !properties.isEmpty else { throw UsageError("set-properties needs at least one <name>=<value>") }
            action = .request(.setProperties(properties: properties, display: display))
        case "mute", "unmute":
            try noMore()
            action = .request(.mute(muted: command == "mute", display: display))
        case "capabilities":
            try noMore()
            action = .capabilities
        case "audio-permission":
            try noMore()
            action = .request(.audioPermission)
        case "pause":
            try noMore()
            action = .request(.pause(display: display))
        case "resume":
            try noMore()
            action = .request(.resume(display: display))
        case "stop":
            try noMore()
            action = .request(.stop(display: display))
        case "stop-playback":
            try noMore()
            action = .request(.stopPlayback(display: display))
        case "play":
            try noMore()
            action = .request(.play(display: display))
        case "restore":
            try noMore()
            action = .request(.restore)
        case "status":
            try noMore()
            action = .request(.status)
        case "quit":
            try noMore()
            action = .quit
        case "windows":
            try noMore()
            action = .windows(all: all, offScreen: offScreen)
        default:
            throw UsageError("unknown command \"\(command)\"")
        }
        let takesItemFlags = command == "set" || command == "set-screensaver"
        if sound, !takesItemFlags, command != "set-playlist" { throw UsageError("--sound only applies to set, set-playlist and set-screensaver") }
        if resetStorage, command != "set" { throw UsageError("--reset-storage only applies to set") }
        if forDisplay != nil, command != "set-screensaver" { throw UsageError("--for-display only applies to set-screensaver") }
        if (!playlistFields.isEmpty || playlistFile != nil), command != "set-playlist" {
            throw UsageError("--name, --order, --mode, --interval, --times, --transition, --transition-seconds, --start, --change-on-video-end, --change-while-paused, --begin-first, --intro, --week-start and --file only apply to set-playlist")
        }
        if allowNetwork, !takesItemFlags { throw UsageError("--allow-network only applies to set and set-screensaver") }
        if presetRoot != nil, !takesItemFlags { throw UsageError("--preset-root only applies to set and set-screensaver") }
        if propertyFlagUsed, !takesItemFlags { throw UsageError("--property only applies to set and set-screensaver") }
        if optionFlagUsed, !takesItemFlags, command != "set-playlist" {
            throw UsageError("--option only applies to set, set-playlist and set-screensaver (set-options takes its values as arguments)")
        }
        if engine != nil, !takesItemFlags, command != "set-playlist" { throw UsageError("--engine only applies to set, set-playlist and set-screensaver") }
        if all || offScreen, command != "windows" { throw UsageError("--all and --off-screen only apply to windows") }
        if display != nil, !["set", "set-properties", "set-options", "mute", "unmute", "pause", "resume", "stop",
                             "set-playlist", "next", "previous", "stop-playback", "play"].contains(command) {
            throw UsageError("--display does not apply to \(command)")
        }
        var invocation = ClientInvocation(action: action)
        invocation.rawJSON = rawJSON
        invocation.socketPath = socketPath
        invocation.timeout = timeout
        return invocation
    }

    public init(action: Action) {
        self.action = action
    }

    /// Splits `<name>=<value>` at the first `=`. The value is JSON when it is one of the scalars a
    /// property can hold (true, false, a number, a quoted string); anything else is plain text, so
    /// `label=hello world` and `color=0.2 0.4 1` need no inner quotes.
    public static func propertyAssignment(_ text: String) throws -> (name: String, value: ControlValue) {
        guard let equals = text.firstIndex(of: "="), equals != text.startIndex else {
            throw UsageError("a property is written <name>=<value>, not \"\(text)\"")
        }
        let name = String(text[..<equals])
        let raw = String(text[text.index(after: equals)...])
        if let parsed = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: [.fragmentsAllowed]),
           let value = ControlValue(jsonObject: parsed) {
            return (name, value)
        }
        return (name, .string(raw))
    }

    /// Splits `<name>=<value>` of a playback option. The value is read as JSON when it parses
    /// (a number, true, false, a quoted string) and is plain text otherwise, so `scaling=fit` and
    /// `background=0 0.5 1` need no inner quotes. Whether the value suits the option is decided
    /// by `OptionChanges.parse`, the same check the agent makes.
    public static func optionAssignment(_ text: String) throws -> (name: String, value: Any) {
        guard let equals = text.firstIndex(of: "="), equals != text.startIndex else {
            throw UsageError("an option is written <name>=<value>, not \"\(text)\"")
        }
        let name = String(text[..<equals])
        let raw = String(text[text.index(after: equals)...])
        if let parsed = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: [.fragmentsAllowed]),
           parsed is NSNumber || parsed is String || parsed is NSNull {
            // `null`: back to the default.
            return (name, parsed)
        }
        return (name, raw)
    }

    /// The options of a command line. What the agent would refuse is refused here already, with
    /// the same words, as a usage error.
    static func options(from object: [String: Any]) throws -> OptionChanges {
        guard !object.isEmpty else { return OptionChanges() }
        switch OptionChanges.parse(object) {
        case .success(let changes): return changes
        case .failure(let failure): throw UsageError(failure.message)
        }
    }

    public static func absolutePath(_ path: String, currentDirectory: String, home: String) -> String {
        var expanded = path
        if path == "~" {
            expanded = home
        } else if path.hasPrefix("~/") {
            expanded = home + String(path.dropFirst(1))
        }
        if !expanded.hasPrefix("/") {
            expanded = currentDirectory + "/" + expanded
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    /// Longest accepted `--timeout`: one day. Larger values are lowered to it.
    public static let maximumTimeout: TimeInterval = 86_400

    /// How long to wait for a reply: `set` may have to remux a large file first, so its default is
    /// the agent's own limit for a `set` on one display plus a margin.
    public var effectiveTimeout: TimeInterval {
        if let timeout { return timeout }
        switch action {
        case .request(.set): return TimeLimits.setRequest + 19
        // A playlist change may try several items, each like a `set`.
        case .request(.setPlaylist), .request(.next), .request(.previous): return TimeLimits.setRequest * 2 + 19
        // The owner answers the system prompt (the agent waits up to 300 s for it).
        case .request(.audioPermission): return 320
        // A screensaver with a wallpaper of its own replies when that wallpaper shows, like `set`.
        case .request(.screensaver(action: .start)): return TimeLimits.setRequest + 19
        // A new layout shows the wallpapers of every display again.
        case .request(.setLayout): return TimeLimits.setRequest * 2 + 19
        case .request(.testDisplays): return 60
        // A profile shows the wallpapers of every display again; a rule may load one.
        case .request(.profile), .request(.setAppRules): return TimeLimits.setRequest * 2 + 19
        default: return 15
        }
    }
}
