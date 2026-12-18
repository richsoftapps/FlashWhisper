//
//  FnKeyMonitor.swift
//  FlashWhisper
//

import AppKit

/// Watches the fn (Globe) key system-wide for push-to-talk.
///
/// Events from other apps only arrive once the app has Accessibility access.
/// The monitor only observes: it cannot stop macOS from also running whatever
/// "Press 🌐 key to" is set to in Keyboard settings.
final class FnKeyMonitor {
    /// fn went down on its own.
    var onPress: () -> Void = {}
    /// fn came back up after `onPress`.
    var onRelease: () -> Void = {}
    /// Another key was used while fn was held, so fn was a modifier
    /// (fn-arrow, fn-F5…), not a request to dictate.
    var onInterrupt: () -> Void = {}

    private var monitors: [Any] = []
    private var isHeld = false

    private static let otherModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// Starts watching. Safe to call again, for example after Accessibility
    /// access has been granted.
    func start() {
        stop()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isHeld = false
    }

    private func handle(_ event: NSEvent) {
        if event.type == .keyDown {
            interruptIfHeld()
            return
        }
        let fnIsDown = event.modifierFlags.contains(.function)
        let hasOtherModifiers = !event.modifierFlags.isDisjoint(with: Self.otherModifiers)

        if fnIsDown, !isHeld, !hasOtherModifiers {
            isHeld = true
            onPress()
        } else if !fnIsDown, isHeld {
            isHeld = false
            onRelease()
        } else if isHeld, hasOtherModifiers {
            interruptIfHeld()
        }
    }

    private func interruptIfHeld() {
        guard isHeld else { return }
        isHeld = false
        onInterrupt()
    }
}
