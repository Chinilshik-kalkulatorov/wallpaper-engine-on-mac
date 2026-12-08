import Foundation

// Round 3 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 3, «Hot keys»,
// capability `hotkeys`): Wallpaper Engine's «Горячие клавиши», without «Скрыть ярлыки рабочего
// стола», «Сделать снимок экрана» and «Редактор».
//
//     {"request":"set-hotkeys","hotkeys":[{"action":"pause","keyCode":35,"modifiers":["control","option","command"]},
//                                         {"action":"wallpaper","keyCode":18,"modifiers":["control","shift"],
//                                          "value":"/abs/item","display":1,"title":"Море"}]}
//
// Probe 4a of step 0 (NOTES.md, round 3): `RegisterEventHotKey` registers in an accessory process
// that launchd started, with no permission and no prompt. Only the owner's own agent registers
// hot keys with the system; every other agent (the tests, `tools/real-pass.sh`, the self-test)
// takes a stand-in that registers nothing and is pressed through the test hook `hotkey`.

/// What a hot key does: Wallpaper Engine's actions of the groups «Воспроизведение», «Общее»,
/// «Окна» and «Сменить обои».
public enum HotkeyAction: String, Codable, CaseIterable, Sendable {
    // «Воспроизведение»
    /// «Приостановить обои»: pause, or go on when every wallpaper is paused.
    case pause
    /// «Остановить обои»: stop playback (Windows «stop»), or play again when every wallpaper is stopped.
    case stop
    /// «Заглушить обои»: sound off, or on when every wallpaper is silent.
    case mute
    /// «Следующие обои».
    case nextwallpaper
    // «Общее»
    /// «Переключение записи звука»: the rule `audio` on or off.
    case togglerecord
    /// «Запустить заставку».
    case screensaver
    // «Окна»
    /// «Обзор обоев»: the window at «Установлено».
    case windowbrowser
    /// «Настройки».
    case windowsettings
    // «Сменить обои»: assigned in the window to a wallpaper, a playlist or a profile.
    case wallpaper
    case playlist
    case profile

    /// What `value` names for this action; nil for an action without one.
    public var valueKind: LoadTarget.Kind? {
        switch self {
        case .wallpaper: return .wallpaper
        case .playlist: return .playlist
        case .profile: return .profile
        default: return nil
        }
    }

    /// The place `--show` opens for the two actions that open the window.
    public var windowPlace: String? {
        switch self {
        case .windowbrowser: return "installed"
        case .windowsettings: return "settings"
        default: return nil
        }
    }
}

/// A modifier key of a hot key.
public enum HotkeyModifier: String, Codable, CaseIterable, Sendable {
    case command, option, control, shift

    /// The Carbon mask (`cmdKey`, `optionKey`, `controlKey`, `shiftKey`).
    public var carbonMask: UInt32 {
        switch self {
        case .command: return 1 << 8
        case .shift: return 1 << 9
        case .option: return 1 << 11
        case .control: return 1 << 12
        }
    }

    /// The order in which a key is written: ⌃⌥⇧⌘.
    public static let writingOrder: [HotkeyModifier] = [.control, .option, .shift, .command]
}

/// One hot key: the combination, the action and what it acts on.
public struct HotkeySpec: RequestShaped, Equatable, Sendable {
    public var action: HotkeyAction
    /// The macOS virtual key code (`kVK_…`), 0 to 127.
    public var keyCode: Int
    public var modifiers: Set<HotkeyModifier>
    /// For `wallpaper`, `playlist` and `profile`: what is loaded.
    public var value: LoadTarget?
    /// For `wallpaper` and `playlist`: the display it is loaded on (Wallpaper Engine's
    /// `location`); every display when absent and `displayUUID` is absent too. A display id as a
    /// client gave it; the agent keeps the display's UUID instead (`displayUUID`) when it knows
    /// the display, because ids change between starts (review of round 3).
    public var display: UInt32?
    /// The display by its UUID (`display` given as a text, or an id the agent turned into one):
    /// what is saved, and what a press looks up among the displays that are attached then.
    public var displayUUID: String?
    /// The client's words for the list (the wallpaper's title), returned unchanged.
    public var title: String?

    public init(action: HotkeyAction, keyCode: Int, modifiers: Set<HotkeyModifier>, value: LoadTarget? = nil, display: UInt32? = nil,
                displayUUID: String? = nil, title: String? = nil) {
        self.action = action
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.value = value
        self.display = display
        self.displayUUID = displayUUID
        self.title = title
    }

    /// Whether the hot key names a display (by id or by UUID).
    public var namesDisplay: Bool { display != nil || displayUUID != nil }

    public static let maximumHotkeys = 100
    public static let keyCodeRange = 0...127

    /// Function keys (F1 to F20): the only keys a combination may also give with Shift alone
    /// (Wallpaper Engine: «Shift + F1»). Every combination needs at least one modifier.
    public static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    public static func parse(_ raw: Any) -> Result<HotkeySpec, Failure> {
        guard let object = raw as? [String: Any] else { return .failure(Failure(.badRequest, "a hot key must be an object")) }
        let known: Set<String> = ["action", "keyCode", "modifiers", "value", "display", "title"]
        if let unknown = object.keys.sorted().first(where: { !known.contains($0) }) {
            return .failure(Failure(.badRequest, "a hot key has no field \"\(unknown)\" (it has action, keyCode, modifiers, value, display and title)"))
        }
        let actions = HotkeyAction.allCases.map(\.rawValue).joined(separator: ", ")
        guard let text = object["action"] as? String, let action = HotkeyAction(rawValue: text) else {
            return .failure(Failure(.invalidProperty, "\"action\" of a hot key takes \(actions)"))
        }
        guard let number = object["keyCode"] as? NSNumber, !ControlRequest.isBoolean(number),
              let keyCode = Int(exactly: number.doubleValue), keyCodeRange.contains(keyCode) else {
            return .failure(Failure(.invalidProperty, "\"keyCode\" of a hot key is a virtual key code from 0 to 127"))
        }
        guard let rawModifiers = object["modifiers"] as? [Any] else {
            return .failure(Failure(.badRequest, "\"modifiers\" of a hot key is an array of command, option, control and shift"))
        }
        var modifiers: Set<HotkeyModifier> = []
        for element in rawModifiers {
            guard let name = element as? String, let modifier = HotkeyModifier(rawValue: name) else {
                return .failure(Failure(.invalidProperty, "\"modifiers\" of a hot key takes command, option, control and shift"))
            }
            modifiers.insert(modifier)
        }
        guard !modifiers.isEmpty else {
            return .failure(Failure(.invalidProperty, "a hot key needs at least one of control, option, shift and command"))
        }
        if modifiers == [.shift], !functionKeys.contains(keyCode) {
            return .failure(Failure(.invalidProperty, "Shift alone makes a hot key only with a function key (F1 to F20)"))
        }
        var spec = HotkeySpec(action: action, keyCode: keyCode, modifiers: modifiers)
        let rawValue = object["value"].flatMap { $0 is NSNull ? nil : $0 }
        if let kind = action.valueKind {
            guard let rawValue else {
                return .failure(Failure(.badRequest, "the hot key action \(action.rawValue) needs \"value\": "
                    + (kind == .wallpaper ? "the wallpaper (a path, or what set takes)" : "the name of the \(kind.rawValue)")))
            }
            switch LoadTarget.parse(rawValue, kind: kind) {
            case .success(let target): spec.value = target
            case .failure(let failure): return .failure(failure.prefixed("value: "))
            }
        } else if rawValue != nil {
            return .failure(Failure(.badRequest, "the hot key action \(action.rawValue) takes no \"value\""))
        }
        if let rawDisplay = object["display"], !(rawDisplay is NSNull) {
            guard action == .wallpaper || action == .playlist else {
                return .failure(Failure(.badRequest, "only the hot keys wallpaper and playlist take \"display\""))
            }
            if let uuid = rawDisplay as? String {
                guard !uuid.isEmpty, uuid.count <= 100, uuid.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                    return .failure(Failure(.badRequest, "\"display\" of a hot key is a display id or a display UUID"))
                }
                spec.displayUUID = uuid
            } else if let number = rawDisplay as? NSNumber, !ControlRequest.isBoolean(number), let id = UInt32(exactly: number.doubleValue) {
                spec.display = id
            } else {
                return .failure(Failure(.badRequest, "\"display\" of a hot key is a display id or a display UUID"))
            }
        }
        if let rawTitle = object["title"], !(rawTitle is NSNull) {
            guard let title = rawTitle as? String, title.count <= 200 else {
                return .failure(Failure(.badRequest, "\"title\" of a hot key is a text of at most 200 characters"))
            }
            spec.title = title
        }
        return .success(spec)
    }

    public var jsonObject: [String: Any] {
        var object: [String: Any] = ["action": action.rawValue, "keyCode": keyCode,
                                     "modifiers": HotkeyModifier.writingOrder.filter { modifiers.contains($0) }.map(\.rawValue)]
        if let value { object["value"] = value.jsonValue }
        if let displayUUID {
            object["display"] = displayUUID
        } else if let display {
            object["display"] = Int(display)
        }
        if let title { object["title"] = title }
        return object
    }

    /// The `hotkeys` of a `set-hotkeys` request: an array, at most `maximumHotkeys`, no
    /// combination twice.
    public static func parseList(_ raw: Any) -> Result<[HotkeySpec], Failure> {
        guard let list = raw as? [Any] else {
            return .failure(Failure(.badRequest, "field \"hotkeys\" must be an array of hot keys (an empty one removes them all)"))
        }
        guard list.count <= maximumHotkeys else {
            return .failure(Failure(.invalidProperty, "at most \(maximumHotkeys) hot keys, not \(list.count)"))
        }
        var hotkeys: [HotkeySpec] = []
        for (index, element) in list.enumerated() {
            switch parse(element) {
            case .success(let spec):
                if let other = hotkeys.firstIndex(where: { $0.combination == spec.combination }) {
                    return .failure(Failure(.invalidProperty, "hot key \(index): \(spec.keyText) is already the hot key \(other) "
                        + "(\(hotkeys[other].action.rawValue)); a combination does one thing"))
                }
                hotkeys.append(spec)
            case .failure(let failure):
                return .failure(failure.prefixed("hot key \(index): "))
            }
        }
        return .success(hotkeys)
    }

    /// The key and its modifiers, which tell one hot key from another.
    public var combination: String {
        "\(keyCode)|" + HotkeyModifier.writingOrder.filter { modifiers.contains($0) }.map(\.rawValue).joined(separator: "+")
    }

    /// The Carbon modifier mask.
    public var carbonModifiers: UInt32 { modifiers.reduce(0) { $0 | $1.carbonMask } }

    /// The combination as the menu writes it: "⌃⌥⌘P", "⇧F1".
    public var keyText: String {
        let symbols: [HotkeyModifier: String] = [.control: "⌃", .option: "⌥", .shift: "⇧", .command: "⌘"]
        return HotkeyModifier.writingOrder.filter { modifiers.contains($0) }.compactMap { symbols[$0] }.joined()
            + (Self.keyNames[keyCode] ?? "key \(keyCode)")
    }

    /// Why the system will not take this combination, decided before asking it: since macOS 15 a
    /// hot key whose modifiers are only Option, or Option and Shift, is refused (Apple's release
    /// notes of macOS Sequoia). Nil when nothing speaks against it.
    public var systemRefusal: String? {
        if modifiers == [.option] || modifiers == [.option, .shift] {
            return "macOS does not take hot keys whose only modifiers are Option or Option and Shift"
        }
        return nil
    }

    /// The names of the keys of a US keyboard by virtual key code, for the menu and the status.
    public static let keyNames: [Int: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M",
        45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'",
        43: ",", 47: ".", 44: "/", 42: "\\", 50: "`",
    ]
}

/// `state.hotkeys[]`: a hot key as it was set, and what became of it.
public struct HotkeyState: Codable, Equatable, Sendable {
    public var action: String
    public var keyCode: Int
    public var modifiers: [String]
    /// "⌃⌥⌘P".
    public var keys: String
    public var value: JSONAny?
    /// The display's id now (absent when the display it names is not attached).
    public var display: UInt32?
    /// The display's UUID, which is what is saved (review of round 3).
    public var displayUUID: String?
    public var title: String?
    /// True while the combination is registered (by the system for the owner's agent; by the
    /// stand-in of a test agent, which `state.hotkeyRegistrar` names).
    public var registered: Bool
    /// Why it is not registered: the system's answer, or the reason it was not asked.
    public var error: String?
    /// How often it was pressed since the agent started.
    public var presses: Int

    public init(spec: HotkeySpec, registered: Bool, error: String?, presses: Int) {
        action = spec.action.rawValue
        keyCode = spec.keyCode
        modifiers = HotkeyModifier.writingOrder.filter { spec.modifiers.contains($0) }.map(\.rawValue)
        keys = spec.keyText
        value = spec.value.flatMap { JSONAny(foundation: $0.jsonValue) }
        display = spec.display
        displayUUID = spec.displayUUID
        title = spec.title
        self.registered = registered
        self.error = error
        self.presses = presses
    }
}

/// Probe 4a of step 0 (NOTES.md, round 3): in an accessory process that launchd started,
/// `RegisterEventHotKey` registered an unlikely combination (status 0, and a second exclusive
/// registration of it was refused as taken), and the unified log of `tccd` held, for that process,
/// only the checks every AppKit process gets at its start (the same as for the same process
/// without a hot key): no request, no prompt, no permission.
///
/// The probe answered its question for the registration only (review of round 3): no press was
/// delivered, because a test may post no key event, and `SystemHotkeyRegistrar` with its Carbon
/// handler has never run in a test. `state.hotkeys[].registered` therefore says that the system
/// holds the combination, not that a press arrives; `presses` of the owner's own agent counts the
/// presses that did arrive, and the owner's first press at the sitting answers the rest. The
/// capability is announced on the registration's answer (a deviation recorded in NOTES.md).
public enum HotkeyProbe {
    public static let passed = true
    /// What the probe answered: "registration" (not yet "delivery").
    public static let answered = "registration"
}

/// Whether hot keys reach the system: `system` (the owner's own agent), `test` (any other agent:
/// nothing is registered, the test hook `hotkey` presses).
public enum HotkeyRegistrarKind: String, Sendable {
    case system
    case test

    /// Only the owner's own agent (its run-time directory is the application's own) registers
    /// with the system: the rule of the audio helper and of the Steam row.
    public static func choose(defaultRuntime: Bool) -> HotkeyRegistrarKind {
        defaultRuntime ? .system : .test
    }
}
