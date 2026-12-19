//
//  TextInserter.swift
//  FlashWhisper
//

import AppKit
import ApplicationServices

/// Types text into whichever app has keyboard focus, by pasting it.
enum TextInserter {
    private static let vKeyCode: CGKeyCode = 9
    private static let returnKeyCode: CGKeyCode = 36

    /// Pastes `text` at the cursor, then puts the previous clipboard back.
    /// - Returns: `false` when the app lacks Accessibility access. The text is
    ///   then left on the clipboard so the user can paste it themselves.
    @discardableResult
    static func insert(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        let previous = snapshot(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard AXIsProcessTrusted() else { return false }

        press(vKeyCode, flags: .maskCommand)

        // Give the target app time to read the clipboard before restoring it.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            restore(previous, to: pasteboard)
        }
        return true
    }

    /// Presses Return in the app with keyboard focus, to send what was typed.
    static func pressReturn() {
        guard AXIsProcessTrusted() else { return }
        press(returnKeyCode, flags: [])
    }

    private static func press(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown)
            // Set even when empty, so a modifier still held from the shortcut
            // is not applied to the key.
            event?.flags = flags
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    private static func snapshot(of pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                contents[type] = item.data(forType: type)
            }
            return contents
        }
    }

    private static func restore(_ snapshot: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let items = snapshot.map { contents in
            let item = NSPasteboardItem()
            for (type, data) in contents {
                item.setData(data, forType: type)
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}
