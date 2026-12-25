//
//  ShortcutAction.swift
//  FlashWhisper
//

import Carbon.HIToolbox
import SwiftUI

/// What a shortcut can do. The order is the order of the Shortcuts pane.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case pushToTalk
    /// Starts and stops a recording on Home. The others are all for dictation.
    case toggleRecording
    case cancelRecording
    case send
    /// Types the last dictation again, wherever the cursor is now.
    case pasteLast
    case mouse

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .pushToTalk: "Push to talk"
        case .toggleRecording: "Record microphone"
        case .cancelRecording: "Cancel dictation"
        case .send: "Send"
        case .pasteLast: "Paste last dictation"
        case .mouse: "Mouse shortcut"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .pushToTalk: "Hold to dictate into any app, release to insert the text"
        case .toggleRecording: "Tap to start a recording that is saved on Home, tap again to stop"
        case .cancelRecording: "Ends the dictation without inserting text"
        case .send: "Press during a dictation to insert the text and press Return"
        case .pasteLast: "Inserts the text of your last dictation again"
        case .mouse: "Tap to start and stop dictating, or hold and release when done"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .pushToTalk: .modifier(keyCode: Shortcut.fnKeyCode)
        case .cancelRecording: .key(keyCode: kVK_Escape, modifiers: [])
        case .pasteLast: .key(keyCode: kVK_ANSI_V, modifiers: [.control, .command])
        // ⌥Space, which it once was, opens other apps on many Macs, and here
        // it would start to record.
        case .toggleRecording, .send, .mouse: nil
        }
    }

    /// Set with a mouse button instead of the keyboard.
    var usesMouse: Bool { self == .mouse }

    /// These only take their key away from other apps during a dictation, so
    /// they can be a plain key like esc or Return.
    private var isOnlyActiveWhileDictating: Bool {
        self == .cancelRecording || self == .send
    }

    /// Whether the shortcut may be given to this action. A shortcut that
    /// starts a recording is taken from every app all the time, so it cannot
    /// be a key that types something.
    func accepts(_ shortcut: Shortcut) -> Bool {
        switch shortcut {
        case .mouse:
            usesMouse
        case .modifier:
            !usesMouse
        case .key(let keyCode, let modifiers):
            !usesMouse && (
                isOnlyActiveWhileDictating
                    || Shortcut.isFunctionKey(keyCode)
                    || !modifiers.subtracting(.shift).isEmpty
            )
        }
    }
}
