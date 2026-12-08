import Foundation

// Increment 11, round 3 of 1.0.0: what the window reads of the agent's state and sends it for the
// round's capabilities (docs/02-architecture.md, "Round 3: the rest of one to one", with the
// message shapes of the agent colleague's `AppRules.swift`, `Hotkeys.swift`, `Profiles.swift`,
// `ControlProtocol.swift` and `Screensaver.swift` of 2026-12-02):
//
//   app-rules            {"request":"set-app-rules","rules":[{app,name,condition,action,target}]}
//                        state.appRules, state.activeAppRule
//   hotkeys              {"request":"set-hotkeys","hotkeys":[{action,keyCode,modifiers,value,display,title}]}
//                        state.hotkeys[].registered, state.hotkeyRegistrar
//   profiles             {"request":"profile","action":"save"|"load"|"delete","name":…,"profile":{…}}
//                        state.profiles; agent-catalog.json gains "profiles"
//   screensaver-displays set-screensaver takes "displays": {uuid: source | null}
//   image                a picture file is a wallpaper of the kind "image"
//   web-user-files       a file or directory property of a web wallpaper takes an absolute path
//   reset-web-storage    "resetStorage": true in set, and {"request":"reset-web-storage","path":…}
//   set-transition       "transition":"fade","transitionSeconds":s in set
//
// Every field is read leniently, as the rest of the client does: a field this version does not
// know is ignored, and a value of an unexpected type is left out.

/// The capability names of round 3, as the agent lists them.
public enum RoundThreeCapability {
    public static let appRules = "app-rules"
    public static let hotkeys = "hotkeys"
    public static let profiles = "profiles"
    public static let screensaverDisplays = "screensaver-displays"
    public static let image = "image"
    public static let webUserFiles = "web-user-files"
    public static let resetWebStorage = "reset-web-storage"
    public static let setTransition = "set-transition"
    public static let all = [appRules, hotkeys, profiles, screensaverDisplays, image, webUserFiles, resetWebStorage, setTransition]
}

/// `state.activeAppRule`: the application rule that holds now.
public struct ActiveAppRuleStatus: Sendable, Equatable {
    public var index: Int
    public var app: String
    public var name: String
    public var condition: String
    public var action: String
    /// What a loading action loads, in the agent's words.
    public var target: String?
    public var holdsOn: [UInt32]
    public var appliesTo: [UInt32]
    public var since: Double?
    public var loaded: Bool?
    public var error: String?

    public init(index: Int, app: String, name: String, condition: String, action: String, target: String? = nil, holdsOn: [UInt32] = [],
                appliesTo: [UInt32] = [], since: Double? = nil, loaded: Bool? = nil, error: String? = nil) {
        self.index = index
        self.app = app
        self.name = name
        self.condition = condition
        self.action = action
        self.target = target
        self.holdsOn = holdsOn
        self.appliesTo = appliesTo
        self.since = since
        self.loaded = loaded
        self.error = error
    }

    static func ids(_ raw: Any?) -> [UInt32] {
        (raw as? [Any] ?? []).prefix(32).compactMap { Lenient.int($0).flatMap { $0 >= 0 && $0 <= Int64(UInt32.max) ? UInt32($0) : nil } }
    }

    static func parse(_ raw: Any?) -> ActiveAppRuleStatus? {
        guard let object = raw as? [String: Any], let app = object["app"] as? String, let action = object["action"] as? String,
              let condition = object["condition"] as? String else { return nil }
        let name = (object["name"] as? String).map { DisplayText.clean($0, limit: 200) } ?? app
        return ActiveAppRuleStatus(index: Lenient.int(object["index"]).map(Int.init) ?? 0, app: DisplayText.clean(app, limit: 255),
                                   name: name.isEmpty ? app : name, condition: DisplayText.clean(condition, limit: 40),
                                   action: DisplayText.clean(action, limit: 40),
                                   target: (object["target"] as? String).map { DisplayText.clean($0, limit: 300) },
                                   holdsOn: ids(object["holdsOn"]), appliesTo: ids(object["appliesTo"]),
                                   since: Lenient.double(object["since"]), loaded: Lenient.bool(object["loaded"]),
                                   error: (object["error"] as? String).map { DisplayText.clean($0, limit: 400) })
    }
}

/// `state.hotkeys[]`: a hot key as the agent took it, and whether it is registered.
public struct HotkeyStatus: Sendable, Equatable {
    public var action: String
    public var keyCode: Int
    public var modifiers: [String]
    /// The agent's writing of the combination, «⌃⌥⌘P».
    public var keys: String
    public var title: String?
    public var display: UInt32?
    public var registered: Bool
    public var error: String?
    public var presses: Int

    public init(action: String, keyCode: Int, modifiers: [String], keys: String, title: String? = nil, display: UInt32? = nil, registered: Bool,
                error: String? = nil, presses: Int = 0) {
        self.action = action
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keys = keys
        self.title = title
        self.display = display
        self.registered = registered
        self.error = error
        self.presses = presses
    }

    static func parseList(_ raw: Any?) -> [HotkeyStatus]? {
        guard let list = raw as? [Any] else { return nil }
        return list.prefix(200).compactMap { entry in
            guard let object = entry as? [String: Any], let action = object["action"] as? String,
                  let keyCode = Lenient.int(object["keyCode"]), (0...127).contains(keyCode) else { return nil }
            return HotkeyStatus(action: DisplayText.clean(action, limit: 40), keyCode: Int(keyCode),
                                modifiers: (object["modifiers"] as? [Any] ?? []).compactMap { $0 as? String },
                                keys: DisplayText.clean(object["keys"] as? String ?? "", limit: 40),
                                title: (object["title"] as? String).map { DisplayText.clean($0, limit: 200) },
                                display: Lenient.int(object["display"]).flatMap { $0 >= 0 && $0 <= Int64(UInt32.max) ? UInt32($0) : nil },
                                registered: Lenient.bool(object["registered"]) ?? false,
                                error: (object["error"] as? String).map { DisplayText.clean($0, limit: 300) },
                                presses: Lenient.int(object["presses"]).map(Int.init) ?? 0)
        }
    }
}

/// `state.profiles[]`: a profile the agent can load by name.
public struct ProfileStatus: Sendable, Equatable {
    public var name: String
    public var layout: String
    public var entries: Int
    /// `catalogue` (the window's list) or `agent` (saved through the agent itself).
    public var origin: String

    static func parseList(_ raw: Any?) -> [ProfileStatus]? {
        guard let list = raw as? [Any] else { return nil }
        return list.prefix(200).compactMap { entry in
            guard let object = entry as? [String: Any], let name = object["name"] as? String else { return nil }
            return ProfileStatus(name: DisplayText.clean(name, limit: 100), layout: DisplayText.clean(object["layout"] as? String ?? "", limit: 20),
                                 entries: Lenient.int(object["entries"]).map(Int.init) ?? 0,
                                 origin: DisplayText.clean(object["origin"] as? String ?? "", limit: 20))
        }
    }
}

extension AgentRequest {
    /// `set-app-rules` (capability `app-rules`): the whole list, in its order; an empty list
    /// removes every rule.
    public static func setAppRules(_ rules: [[String: Any]]) throws -> AgentRequest {
        try AgentRequest(name: "set-app-rules", fields: ["rules": rules])
    }

    /// `set-hotkeys` (capability `hotkeys`): the whole list; an empty list removes them all.
    public static func setHotkeys(_ hotkeys: [[String: Any]]) throws -> AgentRequest {
        try AgentRequest(name: "set-hotkeys", fields: ["hotkeys": hotkeys])
    }

    /// `profile` (capability `profiles`): `load` with the profile itself (the window resolves
    /// its library profile into what the agent shows), or `delete` of a name the agent keeps.
    public static func profile(action: String, name: String?, profile: [String: Any]?) throws -> AgentRequest {
        var fields: [String: Any] = ["action": action]
        if let name { fields["name"] = name }
        if let profile { fields["profile"] = profile }
        return try AgentRequest(name: "profile", fields: fields)
    }

    /// `reset-web-storage` (capability `reset-web-storage`): the web wallpaper's own storage is
    /// emptied; a display that shows it loads the page again.
    public static func resetWebStorage(path: String) throws -> AgentRequest {
        try AgentRequest(name: "reset-web-storage", fields: ["path": path])
    }
}

extension AgentSnapshot {
    /// Reads the blocks of round 3 out of a state object.
    mutating func readRoundThree(_ object: [String: Any]) {
        if let rules = object["appRules"] as? [Any] { appRuleCount = rules.count }
        activeAppRule = ActiveAppRuleStatus.parse(object["activeAppRule"])
        hotkeys = HotkeyStatus.parseList(object["hotkeys"])
        hotkeyRegistrar = (object["hotkeyRegistrar"] as? String).map { DisplayText.clean($0, limit: 20) }
        profiles = ProfileStatus.parseList(object["profiles"])
    }

    /// `display` ids of the agent in the order of `-monitor N`: the main display first, then the
    /// others from left to right (by the left edge of their frame, then their id).
    public var commandLineOrder: [DisplayInfo] {
        let main = displays.first { $0.isMain == true } ?? displays.first
        let others = displays.filter { $0.id != main?.id }.sorted { left, right in
            let a = left.frame?.x ?? Double(left.id), b = right.frame?.x ?? Double(right.id)
            return a == b ? left.id < right.id : a < b
        }
        return (main.map { [$0] } ?? []) + others
    }
}
