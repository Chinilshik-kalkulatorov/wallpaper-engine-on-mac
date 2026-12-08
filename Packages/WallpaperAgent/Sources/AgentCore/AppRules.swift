import CoreGraphics
import Foundation

// Round 3 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 3, «Application
// rules», capability `app-rules`): Wallpaper Engine's «Правила для приложений».
//
//     {"request":"set-app-rules","rules":[{"app":"com.example.game","name":"Game","condition":"fullscreen",
//                                          "action":"pause"}, ...]}
//
// The rules are looked at in their order; the first whose condition holds is the active rule
// (`state.activeAppRule`) and overrides the playback lists (`whenFocused`, `whenCovered`,
// `whenFullscreen`, `whenOtherAudio`) on the displays it applies to. Everything here is pure: the
// agent reads the applications from `NSWorkspace`, the window list and Core Audio's process
// objects (or from the test hook `apps`) and carries the outcome out.

/// When a rule holds (Wallpaper Engine's «Условие»).
public enum AppRuleCondition: String, Codable, CaseIterable, Sendable {
    /// «Запущено»: the application runs. Every display.
    case running
    /// «Выбрано»: the application is in front and has a normal window on the display.
    case focused
    /// The wallpaper's window of the display is covered while the application has a normal window
    /// on that display (Wallpaper Engine's «Развёрнуто» has no counterpart on macOS).
    case covered
    /// «В полный экран»: a normal window of the application fills the display from edge to edge
    /// while the wallpaper's window is covered.
    case fullscreen
    /// «Воспроизводит аудио»: a process of the application plays sound (the source of the
    /// capability `other-audio`). Every display.
    case playingaudio

    /// True for the conditions that hold on single displays.
    public var perDisplay: Bool { self == .focused || self == .covered || self == .fullscreen }
}

/// What a rule does while it holds (Wallpaper Engine's «Воспроизведение обоев»).
public enum AppRuleAction: String, Codable, CaseIterable, Sendable {
    /// «Продолжать работу»: the wallpaper plays, whatever the playback lists say.
    case run
    /// «Заглушить».
    case mute
    /// «Пауза» (on the displays the rule holds on).
    case pause
    /// «Приостановить все»: every display.
    case pauseall
    /// «Остановить (освободить память)»: held and unloaded (not while the window app is open).
    case stop
    /// «Загрузить обои», «Загрузить плейлист», «Загрузить профиль»: shown while the rule holds;
    /// what was shown before comes back when it ends.
    case loadwallpaper
    case loadplaylist
    case loadprofile

    public var loads: Bool { self == .loadwallpaper || self == .loadplaylist || self == .loadprofile }

    /// What the target of this action is.
    public var targetKind: LoadTarget.Kind? {
        switch self {
        case .loadwallpaper: return .wallpaper
        case .loadplaylist: return .playlist
        case .loadprofile: return .profile
        default: return nil
        }
    }

    /// The playback action on a display the rule applies to; nil for the loading actions.
    public var playback: RuleAction? {
        switch self {
        case .run: return .run
        case .mute: return .mute
        case .pause, .pauseall: return .pause
        case .stop: return .stop
        case .loadwallpaper, .loadplaylist, .loadprofile: return nil
        }
    }
}

/// One application rule.
public struct AppRule: RequestShaped, Equatable, Sendable {
    /// The application's bundle identifier.
    public var app: String
    /// Its name as the owner sees it (the window's list); the bundle identifier when none was given.
    public var name: String
    public var condition: AppRuleCondition
    public var action: AppRuleAction
    /// What a loading action loads; nil for the others.
    public var target: LoadTarget?

    public init(app: String, name: String? = nil, condition: AppRuleCondition, action: AppRuleAction, target: LoadTarget? = nil) {
        self.app = app
        self.name = name ?? app
        self.condition = condition
        self.action = action
        self.target = target
    }

    /// Most rules a request may carry.
    public static let maximumRules = 100

    public static func parse(_ raw: Any) -> Result<AppRule, Failure> {
        guard let object = raw as? [String: Any] else { return .failure(Failure(.badRequest, "a rule must be an object")) }
        let known: Set<String> = ["app", "name", "condition", "action", "target"]
        if let unknown = object.keys.sorted().first(where: { !known.contains($0) }) {
            return .failure(Failure(.badRequest, "a rule has no field \"\(unknown)\" (it has app, name, condition, action and target)"))
        }
        guard let app = object["app"] as? String else {
            return .failure(Failure(.badRequest, "a rule needs \"app\": the bundle identifier of the application"))
        }
        if let problem = bundleIdentifierProblem(app) { return .failure(Failure(.invalidProperty, problem)) }
        var name = app
        if let rawName = object["name"], !(rawName is NSNull) {
            guard let text = rawName as? String, !text.isEmpty, text.count <= 200,
                  !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
                return .failure(Failure(.badRequest, "\"name\" of a rule is the application's name, 1 to 200 characters"))
            }
            name = text
        }
        let conditions = AppRuleCondition.allCases.map(\.rawValue).joined(separator: ", ")
        guard let text = object["condition"] as? String, let condition = AppRuleCondition(rawValue: text) else {
            return .failure(Failure(.invalidProperty, "\"condition\" of a rule takes \(conditions)"))
        }
        let actions = AppRuleAction.allCases.map(\.rawValue).joined(separator: ", ")
        guard let actionText = object["action"] as? String, let action = AppRuleAction(rawValue: actionText) else {
            return .failure(Failure(.invalidProperty, "\"action\" of a rule takes \(actions)"))
        }
        var target: LoadTarget?
        let rawTarget = object["target"].flatMap { $0 is NSNull ? nil : $0 }
        if let kind = action.targetKind {
            guard let rawTarget else {
                return .failure(Failure(.badRequest, "the action \(action.rawValue) needs \"target\": "
                    + (kind == .wallpaper ? "the wallpaper (a path, or what set takes)" : "the name of the \(kind.rawValue)")))
            }
            switch LoadTarget.parse(rawTarget, kind: kind) {
            case .success(let parsed): target = parsed
            case .failure(let failure): return .failure(failure.prefixed("target: "))
            }
        } else if rawTarget != nil {
            return .failure(Failure(.badRequest, "the action \(action.rawValue) takes no \"target\""))
        }
        return .success(AppRule(app: app, name: name, condition: condition, action: action, target: target))
    }

    public var jsonObject: [String: Any] {
        var object: [String: Any] = ["app": app, "name": name, "condition": condition.rawValue, "action": action.rawValue]
        if let target { object["target"] = target.jsonValue }
        return object
    }

    /// Nil for a usable bundle identifier.
    public static func bundleIdentifierProblem(_ text: String) -> String? {
        guard !text.isEmpty, text.utf8.count <= 255 else { return "\"app\" of a rule is a bundle identifier of 1 to 255 characters" }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return "\"app\" of a rule is a bundle identifier (letters, digits, dots, hyphens), not \"\(LogText.sanitized(text, limit: 60))\""
        }
        return nil
    }

    /// The `rules` of a `set-app-rules` request: an array, at most `maximumRules`.
    public static func parseList(_ raw: Any) -> Result<[AppRule], Failure> {
        guard let list = raw as? [Any] else {
            return .failure(Failure(.badRequest, "field \"rules\" must be an array of rules (an empty one removes them all)"))
        }
        guard list.count <= maximumRules else {
            return .failure(Failure(.invalidProperty, "at most \(maximumRules) application rules, not \(list.count)"))
        }
        var rules: [AppRule] = []
        for (index, element) in list.enumerated() {
            switch parse(element) {
            case .success(let rule): rules.append(rule)
            case .failure(let failure): return .failure(failure.prefixed("rule \(index): "))
            }
        }
        return .success(rules)
    }
}

/// What the agent saw of the applications at one moment, for the application rules.
public struct AppObservation: Equatable, Sendable {
    /// The bundle identifiers of the applications that run.
    public var running: Set<String>
    /// Those of the applications one of whose processes plays sound.
    public var playingAudio: Set<String>
    /// Per display: the application in front, when it has a normal window there.
    public var focused: [UInt32: Set<String>]
    /// Per display whose wallpaper window is covered: the applications with a normal window there.
    public var covered: [UInt32: Set<String>]
    /// Per display: the applications a normal window of which fills it while its wallpaper is covered.
    public var fullscreen: [UInt32: Set<String>]

    public init(running: Set<String> = [], playingAudio: Set<String> = [], focused: [UInt32: Set<String>] = [:],
                covered: [UInt32: Set<String>] = [:], fullscreen: [UInt32: Set<String>] = [:]) {
        self.running = running
        self.playingAudio = playingAudio
        self.focused = focused
        self.covered = covered
        self.fullscreen = fullscreen
    }
}

/// The rule that holds now, and where.
public struct AppRuleMatch: Equatable, Sendable {
    /// Its place in the list.
    public var index: Int
    public var rule: AppRule
    /// The displays its condition holds on (every display for `running` and `playingaudio`).
    public var holdsOn: [UInt32]
    /// The displays its action applies to: `holdsOn`, or every display for `pauseall` and for
    /// the loading actions of a condition of every display.
    public var appliesTo: [UInt32]

    /// The playback action on `display`, or nil when the rule does not act on it (another display,
    /// a loading action).
    public func playback(on display: UInt32) -> RuleAction? {
        guard appliesTo.contains(display) else { return nil }
        return rule.action.playback
    }

    /// A text that tells one activation from another: the same rule at the same place with the same
    /// target is the same activation (a loading action loads once per activation). The displays
    /// are left out on purpose: a rule that begins to hold on another display stays the same
    /// activation, and the agent loads its target on the displays it gained (review of round 3).
    public var identity: String {
        var target = ""
        if let value = rule.target?.jsonValue {
            if let text = value as? String {
                target = text
            } else if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
                target = String(decoding: data, as: UTF8.self)
            }
        }
        return "\(index)|\(rule.app)|\(rule.condition.rawValue)|\(rule.action.rawValue)|\(target)"
    }
}

public enum AppRules {
    /// The pause reason of a rule that holds a wallpaper (`pause`, `pauseall`, `stop`).
    public static let reason = PauseReason.appRule
    /// The name a rule has in `stoppedBy`, `mutedBy` and the log.
    public static let ruleName = "appRule"

    /// The first rule whose condition holds, with the displays it holds and acts on. `displays`
    /// are the displays there are, in their order.
    public static func match(_ rules: [AppRule], observation: AppObservation, displays: [UInt32]) -> AppRuleMatch? {
        for (index, rule) in rules.enumerated() {
            let holdsOn: [UInt32]
            switch rule.condition {
            case .running:
                holdsOn = observation.running.contains(rule.app) ? displays : []
            case .playingaudio:
                holdsOn = observation.playingAudio.contains(rule.app) ? displays : []
            case .focused:
                holdsOn = displays.filter { observation.focused[$0]?.contains(rule.app) == true }
            case .covered:
                holdsOn = displays.filter { observation.covered[$0]?.contains(rule.app) == true }
            case .fullscreen:
                holdsOn = displays.filter { observation.fullscreen[$0]?.contains(rule.app) == true }
            }
            // A condition of every display holds without a display too: the rule is still the active one.
            let holds: Bool
            switch rule.condition {
            case .running: holds = observation.running.contains(rule.app)
            case .playingaudio: holds = observation.playingAudio.contains(rule.app)
            case .focused, .covered, .fullscreen: holds = !holdsOn.isEmpty
            }
            guard holds else { continue }
            let appliesTo = rule.action == .pauseall ? displays : holdsOn
            return AppRuleMatch(index: index, rule: rule, holdsOn: holdsOn, appliesTo: appliesTo)
        }
        return nil
    }

    /// Which conditions the rules need read: the window list, the application in front, sound.
    public static func reads(_ rules: [AppRule]) -> (windows: Bool, frontmost: Bool, audio: Bool, running: Bool) {
        let conditions = Set(rules.map(\.condition))
        return (windows: !conditions.isDisjoint(with: [.focused, .covered, .fullscreen]),
                frontmost: conditions.contains(.focused),
                audio: conditions.contains(.playingaudio),
                running: conditions.contains(.running))
    }

    /// The applications with a normal window on the display (window server coordinates).
    public static func applicationsWithWindows(on displayBounds: CGRect, windows: [ScreenWindow], own: Set<Int> = []) -> Set<String> {
        Set(windows.filter { PlaybackRules.isNormal($0) && !own.contains($0.number) && $0.bounds.intersects(displayBounds) && !$0.owner.isEmpty }
            .map(\.owner))
    }

    /// The applications a normal window of which fills the display from edge to edge.
    public static func applicationsFillingDisplay(_ displayBounds: CGRect, windows: [ScreenWindow], own: Set<Int> = []) -> Set<String> {
        Set(windows.filter { window in
            !own.contains(window.number) && PlaybackRules.fullscreen(windows: [window], displayBounds: displayBounds, own: own, exempt: [])
        }.map(\.owner))
    }
}

/// `state.activeAppRule`: the application rule that holds now, which drives the window's banner
/// «Правило для приложения … сейчас активно и перекрывает ваши настройки обоев».
public struct ActiveAppRuleState: Codable, Equatable, Sendable {
    /// Its place in `state.appRules`.
    public var index: Int
    public var app: String
    public var name: String
    public var condition: String
    public var action: String
    /// What a loading action loads, in words (a path, a playlist's or a profile's name).
    public var target: String?
    /// The displays its condition holds on, and those its action applies to.
    public var holdsOn: [UInt32]
    public var appliesTo: [UInt32]
    /// Seconds since 1970 when it became active.
    public var since: Double
    /// For a loading action: true once its target shows; what keeps it from showing otherwise.
    public var loaded: Bool?
    public var error: String?
    /// For a loading action: false when the owner chose something else while it held, so that what
    /// showed before does not come back when it ends.
    public var restoresAtEnd: Bool?

    public init(match: AppRuleMatch, since: Double) {
        index = match.index
        app = match.rule.app
        name = match.rule.name
        condition = match.rule.condition.rawValue
        action = match.rule.action.rawValue
        target = match.rule.target?.summary
        holdsOn = match.holdsOn
        appliesTo = match.appliesTo
        self.since = since
    }
}
