import AppKit
import Carbon.HIToolbox

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    /// Carbon modifier mask (cmdKey, optionKey, …).
    var modifiers: UInt32
    var display: String

    static let defaultToggle = KeyCombo(
        keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘B")
    static let defaultSearch = KeyCombo(
        keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘Space")

    init(keyCode: UInt32, modifiers: UInt32, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        var symbols = ""
        if flags.contains(.control) { carbon |= UInt32(controlKey); symbols += "⌃" }
        if flags.contains(.option) { carbon |= UInt32(optionKey); symbols += "⌥" }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey); symbols += "⇧" }
        if flags.contains(.command) { carbon |= UInt32(cmdKey); symbols += "⌘" }
        let code = Int(event.keyCode)
        // Bare keys would swallow normal typing; only function keys may go without modifiers.
        guard carbon != 0 || Self.functionKeys.contains(code) else { return nil }
        let name = Self.specialKeys[code] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(keyCode: UInt32(code), modifiers: carbon, display: symbols + name)
    }

    private static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19,
    ]

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19",
    ]
}

/// System-wide shortcuts via Carbon hot keys, which need no extra permissions.
final class HotkeyCenter {
    enum Action: UInt32, CaseIterable {
        case toggleHidden = 1, toggleAlwaysHidden, search
    }

    static let shared = HotkeyCenter()
    var handler: ((Action) -> Void)?

    private var refs: [Action: EventHotKeyRef] = [:]
    private var registered: [Action: KeyCombo] = [:]
    private var desired: [Action: KeyCombo] = [:]
    private var suspended = false

    func install() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, let action = HotkeyCenter.Action(rawValue: hotKeyID.id) else { return status }
            DispatchQueue.main.async { HotkeyCenter.shared.handler?(action) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func set(_ combos: [Action: KeyCombo]) {
        desired = combos
        sync()
    }

    /// Pauses all shortcuts, e.g. while the user records a new one.
    func suspend(_ on: Bool) {
        suspended = on
        sync()
    }

    private func sync() {
        for action in Action.allCases {
            let want = suspended ? nil : desired[action]
            guard want != registered[action] else { continue }
            if let ref = refs.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
            registered[action] = nil
            guard let combo = want else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4254_5452), id: action.rawValue)  // 'BTTR'
            if RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                refs[action] = ref
                registered[action] = combo
            }
        }
    }
}
