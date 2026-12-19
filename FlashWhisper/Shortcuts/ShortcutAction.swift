//
//  ShortcutAction.swift
//  FlashWhisper
//

import Carbon.HIToolbox
import SwiftUI

/// What a shortcut can do. The order is the order of the Shortcuts pane.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case pushToTalk
    case toggleRecording
    case cancelRecording
    case send
    case mouse

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .pushToTalk: "Push to Talk"
        case .toggleRecording: "Start and Stop"
        case .cancelRecording: "Cancel Recording"
        case .send: "Send"
        case .mouse: "Mouse shortcut"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .pushToTalk: "Hold to record, release when done"
        case .toggleRecording: "Tap to start recording, tap again to stop"
        case .cancelRecording: "Discards the active recording"
        case .send: "Press during a recording to insert the text and press Return"
        case .mouse: "Tap to start and stop, or hold and release when done"
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .pushToTalk: .modifier(keyCode: Shortcut.fnKeyCode)
        case .toggleRecording: .key(keyCode: kVK_Space, modifiers: .option)
        case .cancelRecording: .key(keyCode: kVK_Escape, modifiers: [])
        case .send, .mouse: nil
        }
    }

    /// Set with a mouse button instead of the keyboard.
    var usesMouse: Bool { self == .mouse }

    /// These only take their key away from other apps during a recording, so
    /// they can be a plain key like esc or Return.
    private var isOnlyActiveWhileRecording: Bool {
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
                isOnlyActiveWhileRecording
                    || Shortcut.isFunctionKey(keyCode)
                    || !modifiers.subtracting(.shift).isEmpty
            )
        }
    }
}
