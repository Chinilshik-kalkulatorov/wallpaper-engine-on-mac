import AgentCore
import AppKit
import Carbon.HIToolbox

// Round 3 of 1.0.0 (docs/02-architecture.md, "Increment 11 contract", round 3, «Hot keys»,
// capability `hotkeys`). Probe 4a of step 0 passed on this Mac (NOTES.md, round 3):
// `RegisterEventHotKey` registers in the agent's kind of process (an accessory application that
// launchd started) without a permission or a prompt. It is no event tap and no monitor of the
// keyboard: the system hands the agent exactly the combinations it registered, and nothing else.
// Only the owner's own agent registers with the system; every other agent takes a stand-in that
// registers nothing (`TestHotkeyRegistrar`), whose combinations a test presses with the hook
// `hotkey`. No key event is ever posted.

/// What became of one hot key.
struct HotkeyRegistration: Equatable {
    var registered: Bool
    var error: String?
    var presses = 0
}

/// Registers the combinations and says when one is pressed.
@MainActor
protocol HotkeyRegistering: AnyObject {
    var kind: HotkeyRegistrarKind { get }
    /// Called with the index of the hot key that was pressed.
    var onPress: ((Int) -> Void)? { get set }
    /// Registers these (after letting go of every earlier one); one result per hot key.
    func register(_ hotkeys: [HotkeySpec]) -> [HotkeyRegistration]
    func unregisterAll()
}

/// The owner's agent: Carbon's `RegisterEventHotKey` on the application's event target.
@MainActor
final class SystemHotkeyRegistrar: HotkeyRegistering {
    let kind = HotkeyRegistrarKind.system
    var onPress: ((Int) -> Void)?
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    /// 'DGHK': the signature of the agent's hot keys.
    nonisolated static let signature: OSType = 0x4447_484B

    /// The one registrar whose presses the Carbon handler hands on.
    nonisolated(unsafe) static weak var current: SystemHotkeyRegistrar?

    func register(_ hotkeys: [HotkeySpec]) -> [HotkeyRegistration] {
        unregisterAll()
        installHandler()
        Self.current = self
        return hotkeys.enumerated().map { index, spec in
            if let refusal = spec.systemRefusal { return HotkeyRegistration(registered: false, error: refusal) }
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(spec.keyCode), spec.carbonModifiers,
                                             EventHotKeyID(signature: Self.signature, id: UInt32(index + 1)),
                                             GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
            guard status == noErr, let reference else {
                let text = status == OSStatus(eventHotKeyExistsErr) ? "another program has this combination already"
                    : "the system refused it (status \(status))"
                return HotkeyRegistration(registered: false, error: text)
            }
            references.append(reference)
            return HotkeyRegistration(registered: true)
        }
    }

    func unregisterAll() {
        for reference in references { UnregisterEventHotKey(reference) }
        references = []
    }

    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == SystemHotkeyRegistrar.signature else { return OSStatus(eventNotHandledErr) }
            let index = Int(identifier.id) - 1
            // Carbon calls this on the main thread, from the application's event loop.
            MainActor.assumeIsolated { SystemHotkeyRegistrar.current?.onPress?(index) }
            return noErr
        }, 1, &pressed, nil, &handler)
    }
}

/// Any agent but the owner's own: nothing reaches the system; every combination counts as
/// registered, except one the system would refuse anyway (`HotkeySpec.systemRefusal`).
@MainActor
final class TestHotkeyRegistrar: HotkeyRegistering {
    let kind = HotkeyRegistrarKind.test
    var onPress: ((Int) -> Void)?
    private(set) var registered: [HotkeySpec] = []

    func register(_ hotkeys: [HotkeySpec]) -> [HotkeyRegistration] {
        registered = hotkeys
        return hotkeys.map { spec in
            spec.systemRefusal.map { HotkeyRegistration(registered: false, error: $0) } ?? HotkeyRegistration(registered: true)
        }
    }

    func unregisterAll() { registered = [] }
}

extension AgentController {
    func makeHotkeyRegistrar() -> any HotkeyRegistering {
        switch HotkeyRegistrarKind.choose(defaultRuntime: paths.isDefaultLocation) {
        case .system: return SystemHotkeyRegistrar()
        case .test: return TestHotkeyRegistrar()
        }
    }

    func startHotkeys() {
        hotkeyRegistrar.onPress = { [weak self] index in self?.hotkeyPressed(index) }
        hotkeys = persisted.hotkeys ?? []
        if hotkeyRegistrar.kind == .test {
            log.write("hot keys: this agent registers none with the system (its run-time directory is not the application's own); "
                + "the test hook hotkey presses them")
        }
        guard !hotkeys.isEmpty else { return }
        applyHotkeys()
    }

    func stopHotkeys() {
        hotkeyRegistrar.unregisterAll()
    }

    /// `set-hotkeys`: the hot keys are replaced, saved and registered at once.
    func setHotkeys(_ new: [HotkeySpec]) -> Failure? {
        // A display given by its id is kept by its UUID: ids change between starts (review of
        // round 3). An id the agent does not know stays as given and fails when pressed.
        hotkeys = new.map { spec in
            var spec = spec
            if spec.displayUUID == nil, let id = spec.display, let uuid = displays.first(where: { $0.id == id })?.uuid {
                spec.displayUUID = uuid
                spec.display = nil
            }
            return spec
        }
        persisted.hotkeys = hotkeys.isEmpty ? nil : hotkeys
        save()
        applyHotkeys()
        return nil
    }

    private func applyHotkeys() {
        hotkeyResults = hotkeyRegistrar.register(hotkeys)
        let refused = zip(hotkeys, hotkeyResults).filter { !$0.1.registered }
        log.write("hot keys: \(hotkeys.count), registered \(hotkeys.count - refused.count)"
            + (refused.isEmpty ? "" : "; not registered: " + refused.map { "\($0.0.keyText) (\($0.1.error ?? "?"))" }.joined(separator: ", ")))
    }

    /// `state.hotkeys`; nil while there are none.
    func hotkeyStates() -> [HotkeyState]? {
        guard !hotkeys.isEmpty else { return nil }
        return hotkeys.enumerated().map { index, spec in
            let result = hotkeyResults.indices.contains(index) ? hotkeyResults[index] : HotkeyRegistration(registered: false, error: "not registered yet")
            var state = HotkeyState(spec: spec, registered: result.registered, error: result.error, presses: result.presses)
            if let uuid = spec.displayUUID { state.display = displays.first { $0.uuid == uuid }?.id }
            return state
        }
    }

    /// A registered combination was pressed (or the test hook says so): its action, as the
    /// owner's wish.
    func hotkeyPressed(_ index: Int) {
        guard !isShuttingDown, hotkeys.indices.contains(index), hotkeyResults.indices.contains(index), hotkeyResults[index].registered else { return }
        hotkeyResults[index].presses += 1
        let spec = hotkeys[index]
        log.write("hot key \(spec.keyText): \(spec.action.rawValue)")
        Task { @MainActor in
            if let failure = await self.performHotkey(spec, opening: self.hotkeyRegistrar.kind == .system) {
                self.log.write("hot key \(spec.keyText): \(failure.message)")
            }
        }
    }

    /// What a hot key does. `opening` false (a test agent) says what the two window actions would
    /// open instead of opening it (`lastHotkeyOpening`).
    func performHotkey(_ spec: HotkeySpec, opening: Bool) async -> Failure? {
        let shown = sessions.values.filter { $0.current != nil }
        switch spec.action {
        case .pause:
            // Pause, or go on when everything that shows is paused by the owner.
            let paused = !shown.isEmpty && shown.allSatisfy { $0.policy.reasons.contains(.user) }
            return await perform(paused ? .resume(display: nil) : .pause(display: nil))
        case .stop:
            let stopped = !shown.isEmpty && shown.allSatisfy { $0.policy.reasons.contains(.stopped) }
            return await perform(stopped ? .play(display: nil) : .stopPlayback(display: nil))
        case .mute:
            guard !shown.isEmpty else { return nil }
            let silent = shown.allSatisfy { $0.current?.muted == true }
            return await perform(.mute(muted: !silent, display: nil))
        case .nextwallpaper:
            return await perform(.next(display: nil))
        case .togglerecord:
            var changes = RuleChanges()
            changes.audio = rules.audio == .on ? .off : .on
            return await perform(.setRules(rules: changes))
        case .screensaver:
            return await perform(.screensaver(action: .start))
        case .windowbrowser, .windowsettings:
            guard let place = spec.action.windowPlace else { return nil }
            guard let appBundle else {
                return Failure(.notFound, "the agent does not run from an application bundle, so there is no window to open")
            }
            let wanted = MenuOpening(application: appBundle.path, arguments: ["--show", place])
            lastHotkeyOpening = wanted
            guard opening else {
                log.write("TEST HOOK: the hot key would open \(appBundle.path) --show \(place)")
                return nil
            }
            openFromMenu(wanted)
            return nil
        case .wallpaper, .playlist, .profile:
            guard let value = spec.value else { return nil }
            var display = spec.display
            if let uuid = spec.displayUUID {
                guard let id = displays.first(where: { $0.uuid == uuid })?.id else {
                    return Failure(.noDisplay, "the display \(uuid) of this hot key is not attached")
                }
                display = id
            }
            return await load(value, on: display.map { [$0] } ?? [], everyDisplay: !spec.namesDisplay, origin: .owner)
        }
    }

    /// Test hook `hotkey`: `index` (the hot key's place) or `keyCode` with `modifiers` (names
    /// separated by commas): as if the combination had been pressed. Only for a test agent.
    func testHookHotkey(_ values: [String: ControlValue]) async -> Failure? {
        guard hotkeyRegistrar.kind == .test else { return Failure(.badRequest, "this agent registers hot keys with the system; a test presses none") }
        var index: Int?
        if case .number(let number)? = values["index"] { index = Int(exactly: number) }
        if index == nil, case .number(let code)? = values["keyCode"] {
            var modifiers: Set<HotkeyModifier> = []
            if case .string(let text)? = values["modifiers"] {
                for name in text.split(separator: ",") {
                    guard let modifier = HotkeyModifier(rawValue: name.trimmingCharacters(in: .whitespaces)) else {
                        return Failure(.badRequest, "\"modifiers\" takes command, option, control and shift")
                    }
                    modifiers.insert(modifier)
                }
            }
            let combination = HotkeySpec(action: .pause, keyCode: Int(code), modifiers: modifiers).combination
            index = hotkeys.firstIndex { $0.combination == combination }
        }
        guard let index, hotkeys.indices.contains(index) else { return Failure(.badRequest, "no hot key has that index or combination") }
        guard hotkeyResults.indices.contains(index), hotkeyResults[index].registered else {
            return Failure(.badRequest, "that hot key is not registered: \(hotkeyResults.indices.contains(index) ? hotkeyResults[index].error ?? "" : "")")
        }
        hotkeyResults[index].presses += 1
        let spec = hotkeys[index]
        log.write("TEST HOOK: hot key \(spec.keyText) pressed: \(spec.action.rawValue)")
        lastHotkeyOpening = nil
        return await performHotkey(spec, opening: false)
    }
}
