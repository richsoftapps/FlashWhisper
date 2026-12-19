//
//  Shortcut.swift
//  FlashWhisper
//

import AppKit
import Carbon.HIToolbox

/// The modifiers held with a key, without telling left from right.
nonisolated struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int

    static let control = ShortcutModifiers(rawValue: 1 << 0)
    static let option = ShortcutModifiers(rawValue: 1 << 1)
    static let shift = ShortcutModifiers(rawValue: 1 << 2)
    static let command = ShortcutModifiers(rawValue: 1 << 3)

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(_ flags: CGEventFlags) {
        var modifiers: ShortcutModifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        self = modifiers
    }

    init(_ flags: NSEvent.ModifierFlags) {
        self.init(CGEventFlags(rawValue: UInt64(flags.rawValue)))
    }

    /// In the order macOS shows them in menus.
    var symbols: [String] {
        var symbols: [String] = []
        if contains(.control) { symbols.append("⌃") }
        if contains(.option) { symbols.append("⌥") }
        if contains(.shift) { symbols.append("⇧") }
        if contains(.command) { symbols.append("⌘") }
        return symbols
    }
}

/// Something the user presses to control dictation from any app.
nonisolated enum Shortcut: Codable, Hashable, Sendable {
    /// A key, with or without modifiers: ⌥Space, esc, F5.
    case key(keyCode: Int, modifiers: ShortcutModifiers)
    /// One modifier key on its own, left and right told apart: fn, Left ⌥.
    case modifier(keyCode: Int)
    /// A mouse button other than the left and right ones.
    case mouse(button: Int)

    /// One label per keycap, in the order they are shown.
    var keycaps: [String] {
        switch self {
        case .key(let keyCode, let modifiers):
            modifiers.symbols + [Self.keyName(for: keyCode)]
        case .modifier(let keyCode):
            [Self.modifierKeys[keyCode]?.name ?? String(localized: "Key \(keyCode)")]
        case .mouse(let button):
            [button == 2 ? String(localized: "Middle Button") : String(localized: "Mouse \(button + 1)")]
        }
    }

    /// The keycaps as one string, for use in a sentence.
    var label: String {
        switch self {
        case .key(let keyCode, let modifiers):
            modifiers.symbols.joined() + Self.keyName(for: keyCode)
        default:
            keycaps.joined()
        }
    }

    // MARK: Modifier keys

    struct ModifierKey {
        /// The bit set in an event's flags while this very key is down.
        let mask: UInt64
        let modifiers: ShortcutModifiers
        let name: String
    }

    static let fnKeyCode = kVK_Function

    /// The keys that send `flagsChanged`, by key code. Caps Lock is left out:
    /// it is a switch, not a key to hold.
    static let modifierKeys: [Int: ModifierKey] = [
        kVK_Function: ModifierKey(mask: CGEventFlags.maskSecondaryFn.rawValue, modifiers: [], name: "fn"),
        kVK_Control: ModifierKey(mask: 0x1, modifiers: .control, name: String(localized: "Left ⌃")),
        kVK_Shift: ModifierKey(mask: 0x2, modifiers: .shift, name: String(localized: "Left ⇧")),
        kVK_RightShift: ModifierKey(mask: 0x4, modifiers: .shift, name: String(localized: "Right ⇧")),
        kVK_Command: ModifierKey(mask: 0x8, modifiers: .command, name: String(localized: "Left ⌘")),
        kVK_RightCommand: ModifierKey(mask: 0x10, modifiers: .command, name: String(localized: "Right ⌘")),
        kVK_Option: ModifierKey(mask: 0x20, modifiers: .option, name: String(localized: "Left ⌥")),
        kVK_RightOption: ModifierKey(mask: 0x40, modifiers: .option, name: String(localized: "Right ⌥")),
        kVK_RightControl: ModifierKey(mask: 0x2000, modifiers: .control, name: String(localized: "Right ⌃")),
    ]

    /// Key codes of the modifier keys that are down, read from an event's flags.
    static func pressedModifierKeys(in flags: UInt64) -> Set<Int> {
        Set(modifierKeys.filter { flags & $0.value.mask != 0 }.keys)
    }

    // MARK: Key names

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Escape: "esc", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌅",
        kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    /// Function keys type nothing, so they can be shortcuts without a modifier.
    static func isFunctionKey(_ keyCode: Int) -> Bool {
        functionKeys[keyCode] != nil
    }

    static func keyName(for keyCode: Int) -> String {
        functionKeys[keyCode] ?? specialKeys[keyCode] ?? character(for: keyCode)
            ?? String(localized: "Key \(keyCode)")
    }

    /// What the key types on the current Latin keyboard layout, so the name
    /// stays the same while typing in Korean or Japanese.
    private static func character(for keyCode: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data

        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = layout.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress,
                UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).uppercased()
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}
