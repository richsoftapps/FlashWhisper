//
//  KeyboardLayout.swift
//  FlashWhisper
//

import Carbon.HIToolbox
import CoreGraphics

/// The keys of a MacBook's keyboard and where they are, one unit being the
/// width of a letter key with the gap next to it.
struct KeyboardKey: Identifiable {
    enum Face {
        /// What it types, with what it types with Shift above it if that is printed on it.
        case character(String, shifted: String?)
        /// A symbol in the corner and a name below it, like ⌘ command.
        case named(symbol: String?, name: String)
        case blank
    }

    let id: Int
    /// `nil` for the one key that sends none: Touch ID.
    let keyCode: Int?
    let frame: CGRect
    let face: Face
}

enum KeyboardLayout {
    static let size = CGSize(width: 14.5, height: 6)

    static let keys = makeKeys()

    /// The keys to press for a shortcut, or `nil` if one of them is not on
    /// this keyboard, such as F13 or a mouse button.
    static func keys(for shortcut: Shortcut) -> [KeyboardKey]? {
        let codes: [Int]
        switch shortcut {
        case .modifier(let keyCode):
            codes = [keyCode]
        case .key(let keyCode, let modifiers):
            // Either side will do. The left ones are what most people use.
            let sides: [(ShortcutModifiers, Int)] = [
                (.control, kVK_Control), (.option, kVK_Option), (.shift, kVK_Shift), (.command, kVK_Command),
            ]
            codes = sides.filter { modifiers.contains($0.0) }.map(\.1) + [keyCode]
        case .mouse:
            return nil
        }
        let found = codes.compactMap { code in keys.first { $0.keyCode == code } }
        return found.count == codes.count ? found : nil
    }

    // MARK: Rows

    private typealias Entry = (keyCode: Int?, width: CGFloat, face: KeyboardKey.Face)

    private static func makeKeys() -> [KeyboardKey] {
        let functionRow: [Entry] = [named(kVK_Escape, 1.5, "esc")] + [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        ].map { character($0) } + [(nil, 1, .blank)]
        let numberRow: [Entry] = [
            kVK_ANSI_Grave, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6,
            kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0, kVK_ANSI_Minus, kVK_ANSI_Equal,
        ].map { character($0) } + [named(kVK_Delete, 1.5, "delete")]
        let topRow: [Entry] = [named(kVK_Tab, 1.5, "tab")] + [
            kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_R, kVK_ANSI_T, kVK_ANSI_Y, kVK_ANSI_U,
            kVK_ANSI_I, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket, kVK_ANSI_Backslash,
        ].map { character($0) }
        let homeRow: [Entry] = [named(kVK_CapsLock, 1.75, "caps lock")] + [
            kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_J,
            kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_Semicolon, kVK_ANSI_Quote,
        ].map { character($0) } + [named(kVK_Return, 1.75, "return")]
        let bottomRow: [Entry] = [named(kVK_Shift, 2.25, "shift", "⇧")] + [
            kVK_ANSI_Z, kVK_ANSI_X, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_B, kVK_ANSI_N, kVK_ANSI_M,
            kVK_ANSI_Comma, kVK_ANSI_Period, kVK_ANSI_Slash,
        ].map { character($0) } + [named(kVK_RightShift, 2.25, "shift", "⇧")]
        let modifierRow: [Entry] = [
            named(kVK_Function, 1, "fn", "🌐"), named(kVK_Control, 1, "control", "⌃"),
            named(kVK_Option, 1, "option", "⌥"), named(kVK_Command, 1.25, "command", "⌘"),
            (kVK_Space, 5, .blank),
            named(kVK_RightCommand, 1.25, "command", "⌘"), named(kVK_RightOption, 1, "option", "⌥"),
        ]

        var keys: [KeyboardKey] = []
        func add(_ keyCode: Int?, _ frame: CGRect, _ face: KeyboardKey.Face) {
            keys.append(KeyboardKey(id: keys.count, keyCode: keyCode, frame: frame, face: face))
        }
        for (row, entries) in [functionRow, numberRow, topRow, homeRow, bottomRow, modifierRow].enumerated() {
            var x: CGFloat = 0
            for entry in entries {
                add(entry.keyCode, CGRect(x: x, y: CGFloat(row), width: entry.width, height: 1), entry.face)
                x += entry.width
            }
        }
        // The arrows are half as high as the others.
        add(kVK_LeftArrow, CGRect(x: 11.5, y: 5.5, width: 1, height: 0.5), .character("←", shifted: nil))
        add(kVK_UpArrow, CGRect(x: 12.5, y: 5, width: 1, height: 0.5), .character("↑", shifted: nil))
        add(kVK_DownArrow, CGRect(x: 12.5, y: 5.5, width: 1, height: 0.5), .character("↓", shifted: nil))
        add(kVK_RightArrow, CGRect(x: 13.5, y: 5.5, width: 1, height: 0.5), .character("→", shifted: nil))
        return keys
    }

    private static func named(_ keyCode: Int, _ width: CGFloat, _ name: String, _ symbol: String? = nil) -> Entry {
        (keyCode, width, .named(symbol: symbol, name: name))
    }

    /// Named after what it types on the layout in use, as in Settings.
    private static func character(_ keyCode: Int) -> Entry {
        let name = Shortcut.keyName(for: keyCode)
        // Only where the key is the one of a US keyboard is it known what else is on it.
        let shifted = usCharacters[keyCode].flatMap { $0.base == name ? $0.shifted : nil }
        return (keyCode, 1, .character(name, shifted: shifted))
    }

    private static let usCharacters: [Int: (base: String, shifted: String)] = [
        kVK_ANSI_Grave: ("`", "~"), kVK_ANSI_1: ("1", "!"), kVK_ANSI_2: ("2", "@"), kVK_ANSI_3: ("3", "#"),
        kVK_ANSI_4: ("4", "$"), kVK_ANSI_5: ("5", "%"), kVK_ANSI_6: ("6", "^"), kVK_ANSI_7: ("7", "&"),
        kVK_ANSI_8: ("8", "*"), kVK_ANSI_9: ("9", "("), kVK_ANSI_0: ("0", ")"), kVK_ANSI_Minus: ("-", "_"),
        kVK_ANSI_Equal: ("=", "+"), kVK_ANSI_LeftBracket: ("[", "{"), kVK_ANSI_RightBracket: ("]", "}"),
        kVK_ANSI_Backslash: ("\\", "|"), kVK_ANSI_Semicolon: (";", ":"), kVK_ANSI_Quote: ("'", "\""),
        kVK_ANSI_Comma: (",", "<"), kVK_ANSI_Period: (".", ">"), kVK_ANSI_Slash: ("/", "?"),
    ]
}
