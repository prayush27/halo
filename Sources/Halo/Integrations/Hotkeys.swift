import AppKit
import Carbon.HIToolbox

/// Things a global hotkey can do.
enum HotkeyAction: String, CaseIterable, Codable, Sendable {
    case startStop, pauseResume, back, forward, restart

    var label: String {
        switch self {
        case .startStop: return "Start / stop prompter"
        case .pauseResume: return "Pause / resume"
        case .back: return "Back a sentence"
        case .forward: return "Forward a sentence"
        case .restart: return "Restart from the top"
        }
    }

    /// Carbon hotkey id (stable, 1-based).
    var id: UInt32 { UInt32(Self.allCases.firstIndex(of: self)! + 1) }

    @MainActor
    func perform() {
        let m = AppModel.shared
        switch self {
        case .startStop: m.isLive ? m.stop() : m.start()
        case .pauseResume: if m.isLive { m.togglePause() }
        case .back: if m.isLive { m.stepSentence(-1) }
        case .forward: if m.isLive { m.stepSentence(1) }
        case .restart: if m.isLive { m.restart() }
        }
    }
}

/// A key plus modifiers, stored as Carbon virtual key code + Carbon modifier mask.
struct KeyCombo: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let hyper = UInt32(controlKey | optionKey | cmdKey)

    /// Global shortcuts need ⌘ or ⌃ (F-keys excepted): Shift- or Option-only combos would swallow ordinary typing.
    var isAllowedGlobally: Bool {
        modifiers & UInt32(cmdKey | controlKey) != 0 || ShortcutText.fKeys.contains(Int(keyCode))
    }

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    static func keyName(_ code: UInt32) -> String {
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_Return: return "↩"
        case kVK_Escape: return "⎋"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_R: return "R"
        default: return "key \(code)"
        }
    }
}

/// Persisted hotkey bindings (UserDefaults). A missing entry means "use the default"; an explicit nil-out disables.
enum HotkeyStore {
    private static let key = "halo.hotkeys.v1"

    static let defaults: [HotkeyAction: KeyCombo] = [
        .startStop: KeyCombo(keyCode: UInt32(kVK_ANSI_P), modifiers: KeyCombo.hyper),
        .pauseResume: KeyCombo(keyCode: UInt32(kVK_Space), modifiers: KeyCombo.hyper),
        .back: KeyCombo(keyCode: UInt32(kVK_UpArrow), modifiers: KeyCombo.hyper),
        .forward: KeyCombo(keyCode: UInt32(kVK_DownArrow), modifiers: KeyCombo.hyper),
        .restart: KeyCombo(keyCode: UInt32(kVK_ANSI_R), modifiers: KeyCombo.hyper),
    ]

    /// Stored overrides: action → combo, or `nil` (JSON null) for disabled.
    private static var overrides: [String: KeyCombo?] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let d = try? JSONDecoder().decode([String: KeyCombo?].self, from: data) else { return [:] }
            return d
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static func binding(for action: HotkeyAction) -> KeyCombo? {
        if let o = overrides[action.rawValue] { return o?.isAllowedGlobally == true ? o : nil }
        return defaults[action]
    }

    static var bindings: [HotkeyAction: KeyCombo] {
        Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.compactMap { a in binding(for: a).map { (a, $0) } })
    }

    /// Rebind (or pass nil to disable). Re-registers immediately.
    /// The other action already bound to `combo`, if any.
    static func action(boundTo combo: KeyCombo, except action: HotkeyAction) -> HotkeyAction? {
        HotkeyAction.allCases.first { $0 != action && binding(for: $0) == combo }
    }

    @MainActor
    static func set(_ combo: KeyCombo?, for action: HotkeyAction) {
        var o = overrides
        o[action.rawValue] = .some(combo)
        overrides = o
        GlobalHotkeys.shared.reload()
    }

    @MainActor
    static func resetToDefaults() {
        UserDefaults.standard.removeObject(forKey: key)
        GlobalHotkeys.shared.reload()
    }
}

/// System-wide hotkeys via Carbon `RegisterEventHotKey` — works while Zoom/Keynote is frontmost and needs no
/// Accessibility permission (unlike an NSEvent global monitor).
@MainActor
final class GlobalHotkeys {
    static let shared = GlobalHotkeys()

    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    /// Actions whose combo was already taken by another app.
    private(set) var conflicts: [HotkeyAction] = []
    static let signature: OSType = 0x48414C4F // 'HALO'

    func install() {
        guard handler == nil else { reload(); return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard err == noErr, hk.signature == GlobalHotkeys.signature,
                  let action = HotkeyAction.allCases.first(where: { $0.id == hk.id }) else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { MainActor.assumeIsolated { action.perform() } }
            return noErr
        }, 1, &spec, nil, &handler)
        if status != noErr { NSLog("Halo: InstallEventHandler failed \(status)") }
        reload()
    }

    func reload() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        conflicts.removeAll()
        for (action, combo) in HotkeyStore.bindings {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.id)
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { conflicts.append(action) }
        }
        if !conflicts.isEmpty {
            NSLog("Halo: hotkeys already in use by another app: \(conflicts.map(\.rawValue))")
        }
    }

    /// Human-readable list for menus / help.
    var summary: String {
        HotkeyAction.allCases.compactMap { a in HotkeyStore.binding(for: a).map { "\($0.display)  \(a.label)" } }
            .joined(separator: "\n")
    }
}
