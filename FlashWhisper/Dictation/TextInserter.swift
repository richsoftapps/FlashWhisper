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
    private typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]
    private static var pendingRestore: (change: Int, original: Snapshot)?

    /// Pastes `text` at the cursor, then puts the previous clipboard back.
    /// - Returns: `false` when the app lacks Accessibility access. The text is
    ///   then left on the clipboard so the user can paste it themselves.
    @discardableResult
    static func insert(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        // Two queued dictations can finish within the same restore window.
        // Carry forward the original clipboard, never a temporary dictation.
        let previous: Snapshot
        if let pendingRestore, pendingRestore.change == pasteboard.changeCount {
            previous = pendingRestore.original
        } else {
            previous = snapshot(of: pasteboard)
        }
        pendingRestore = nil
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard AXIsProcessTrusted() else { return false }

        let change = pasteboard.changeCount
        pendingRestore = (change, previous)
        press(vKeyCode, flags: .maskCommand)

        // Give the target app time to read the clipboard before restoring it.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard let pending = pendingRestore, pending.change == change else { return }
            pendingRestore = nil
            // Preserve anything the user copied after the paste.
            if pasteboard.changeCount == change {
                restore(pending.original, to: pasteboard)
            }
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

    private static func snapshot(of pasteboard: NSPasteboard) -> Snapshot {
        (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                contents[type] = item.data(forType: type)
            }
            return contents
        }
    }

    private static func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard) {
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
