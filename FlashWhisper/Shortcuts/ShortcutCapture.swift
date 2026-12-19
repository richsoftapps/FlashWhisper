//
//  ShortcutCapture.swift
//  FlashWhisper
//

import AppKit

/// Reads the next key, modifier or mouse button pressed in the app, for
/// recording a shortcut in Settings.
final class ShortcutCapture {
    private var monitor: Any?
    /// A modifier key that is down on its own. It becomes the shortcut if it
    /// comes back up before anything else is pressed.
    private var loneModifier: Int?

    /// Calls `onCapture` with the first shortcut the action accepts, or
    /// `onCancel` when the user clicks somewhere instead.
    func begin(
        for action: ShortcutAction,
        onCapture: @escaping (Shortcut) -> Void,
        onCancel: @escaping () -> Void
    ) {
        end()
        let mask: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .otherMouseDown, .leftMouseDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .leftMouseDown:
                onCancel()
                return event

            case .otherMouseDown:
                guard action.usesMouse else { return event }
                onCapture(.mouse(button: event.buttonNumber))
                return nil

            case .keyDown:
                loneModifier = nil
                let shortcut = Shortcut.key(
                    keyCode: Int(event.keyCode), modifiers: ShortcutModifiers(event.modifierFlags)
                )
                if action.accepts(shortcut) {
                    onCapture(shortcut)
                } else if action.usesMouse, event.keyCode == 53 {
                    // esc: the only key that means something here.
                    onCancel()
                } else {
                    NSSound.beep()
                }
                return nil

            case .flagsChanged:
                guard !action.usesMouse else { return event }
                let key = Int(event.keyCode)
                let pressed = Shortcut.pressedModifierKeys(in: UInt64(event.modifierFlags.rawValue))
                if pressed == [key] {
                    loneModifier = key
                } else {
                    let released = pressed.isEmpty && loneModifier == key
                    loneModifier = nil
                    if released { onCapture(.modifier(keyCode: key)) }
                }
                return event

            default:
                return event
            }
        }
    }

    func end() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        loneModifier = nil
    }
}
