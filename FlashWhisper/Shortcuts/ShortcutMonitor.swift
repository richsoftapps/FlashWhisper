//
//  ShortcutMonitor.swift
//  FlashWhisper
//

import AppKit

/// Watches the keyboard and mouse system-wide for the dictation shortcuts.
///
/// Uses an event tap, which only exists once the app has Accessibility
/// access. Unlike an event monitor it can keep a shortcut from also reaching
/// the app in front, so ⌥Space does not type a space there. A modifier key on
/// its own (fn, Left ⌥) is only observed: macOS still does whatever it does
/// with that key.
final class ShortcutMonitor {
    /// Whether a recording is running, which decides what a shortcut does.
    var isRecording: () -> Bool = { false }
    var onStart: () -> Void = {}
    /// Starts recording without showing or sounding it yet: a modifier key
    /// has gone down, which may turn out to be a tap. Followed by `onReveal`
    /// if the key is still held after the hold delay, or by `onDiscard`.
    var onStartQuietly: () -> Void = {}
    var onReveal: () -> Void = {}
    var onDiscard: () -> Void = {}
    /// `send` is true when the text should be followed by Return.
    var onFinish: (_ send: Bool) -> Void = { _ in }
    var onCancel: () -> Void = {}

    /// What the tap reads from an event before handing it over.
    nonisolated struct Input: Sendable {
        var type: CGEventType
        var keyCode: Int
        var flags: UInt64
        var button: Int
        var isRepeat: Bool
    }

    /// Holding the mouse button at least this long makes it push-to-talk.
    private static let holdThreshold: TimeInterval = 0.4
    /// A modifier key on its own (fn, Left ⌥) counts as push-to-talk only
    /// once it has been held this long. Those keys are pressed briefly all
    /// the time, to switch input source or open the emoji picker, or a
    /// moment ahead of the key they modify, and none of that is dictation.
    /// The microphone records from the moment the key goes down, so no
    /// speech is lost; until the delay is over nothing shows or sounds, and
    /// letting go before it throws the recording away.
    private static let modifierHoldDelay: Duration = .milliseconds(300)

    private let store: ShortcutStore
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// The key of a push-to-talk key shortcut that is being held.
    private var heldKey: Int?
    /// A modifier key that went down on its own and is still the only one.
    private var pendingModifier: Int?
    /// Waits out `modifierHoldDelay`, then reveals the recording.
    private var modifierHold: Task<Void, Never>?
    /// Whether the modifier held for push-to-talk has been held long enough
    /// for its recording to count.
    private var modifierStartedRecording = false
    /// When the mouse shortcut went down, and whether that started a recording.
    private var mousePress: (time: TimeInterval, startedRecording: Bool)?

    init(store: ShortcutStore = .shared) {
        self.store = store
    }

    /// Starts watching. Safe to call again, for example after Accessibility
    /// access has been granted.
    func start() {
        if let tap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            // A tap that lost Accessibility access stays switched off, even
            // after access is given back: only a new one works again.
            if CGEvent.tapIsEnabled(tap: tap) { return }
        }
        stop()

        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let input = Input(
                    type: type,
                    keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
                    flags: event.flags.rawValue,
                    button: Int(event.getIntegerValueField(.mouseEventButtonNumber)),
                    isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                )
                nonisolated(unsafe) let pointer = userInfo
                // The tap is on the main run loop.
                let isConsumed = MainActor.assumeIsolated {
                    Unmanaged<ShortcutMonitor>.fromOpaque(pointer).takeUnretainedValue().handle(input)
                }
                return isConsumed ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        // No Accessibility access yet.
        guard let tap else { return }

        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        reset()
    }

    private func reset() {
        heldKey = nil
        pendingModifier = nil
        // A recording still waiting out the hold delay is hidden: the
        // cancel or finish that follows a reset does not reach it.
        if modifierHold != nil, !endModifierHold() { onDiscard() }
        mousePress = nil
    }

    // MARK: Events

    /// - Returns: `true` to keep the event from every other app.
    private func handle(_ input: Input) -> Bool {
        switch input.type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches a tap off when it was slow to answer.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        default:
            break
        }
        // Settings is recording a shortcut: let every key through to it.
        guard store.capturingAction == nil else {
            reset()
            return false
        }
        switch input.type {
        case .keyDown: return keyDown(input)
        case .keyUp: return keyUp(input)
        case .flagsChanged:
            flagsChanged(input)
            return false
        case .otherMouseDown: return mouseDown(input)
        case .otherMouseUp: return mouseUp(input)
        default: return false
        }
    }

    private func keyDown(_ input: Input) -> Bool {
        let modifiers = ShortcutModifiers(CGEventFlags(rawValue: input.flags))
        var action = store.action(for: .key(keyCode: input.keyCode, modifiers: modifiers))
        // A modifier held as a shortcut need not be part of the key pressed
        // with it: Return sends while Left ⌥ is held to talk.
        if action == nil, let pendingModifier, let key = Shortcut.modifierKeys[pendingModifier] {
            action = store.action(for: .key(keyCode: input.keyCode, modifiers: modifiers.subtracting(key.modifiers)))
        }

        switch action {
        case .cancelRecording where isRecording():
            reset()
            onCancel()
            return true
        case .send where isRecording():
            reset()
            onFinish(true)
            return true
        case .toggleRecording:
            if !input.isRepeat {
                // With Left ⌥ to talk and ⌥Space to start, ⌥ has just begun a
                // recording of its own: drop that one first.
                interruptPendingModifier()
                if isRecording() { onFinish(false) } else { onStart() }
            }
            return true
        case .pushToTalk:
            if !input.isRepeat {
                interruptPendingModifier()
                heldKey = input.keyCode
                onStart()
            }
            return true
        default:
            // Another key was used with the modifier, so it was a modifier
            // (fn-arrow, ⌥E…), not a request to dictate.
            interruptPendingModifier()
            return false
        }
    }

    private func keyUp(_ input: Input) -> Bool {
        guard input.keyCode == heldKey else { return false }
        heldKey = nil
        onFinish(false)
        return true
    }

    private func flagsChanged(_ input: Input) {
        let key = input.keyCode
        guard Shortcut.modifierKeys[key] != nil else { return }
        let pressed = Shortcut.pressedModifierKeys(in: input.flags)

        if pressed.contains(key) {
            // Went down. It only counts while it is the one modifier held.
            guard pressed == [key], heldKey == nil, let action = store.action(for: .modifier(keyCode: key)) else {
                interruptPendingModifier()
                return
            }
            pendingModifier = key
            if action == .pushToTalk { beginModifierHold(key) }
        } else if pendingModifier == key {
            // Came back up with nothing else pressed meanwhile.
            pendingModifier = nil
            let startedRecording = endModifierHold()
            switch store.action(for: .modifier(keyCode: key)) {
            // Let go before the hold delay: a tap, which is not for dictation.
            case .pushToTalk: if startedRecording { onFinish(false) } else { onDiscard() }
            case .toggleRecording: if isRecording() { onFinish(false) } else { onStart() }
            case .cancelRecording: if isRecording() { onCancel() }
            case .send: if isRecording() { onFinish(true) }
            default: break
            }
        }
    }

    private func interruptPendingModifier() {
        guard let key = pendingModifier else { return }
        pendingModifier = nil
        guard store.action(for: .modifier(keyCode: key)) == .pushToTalk else { return }
        if endModifierHold() { onCancel() } else { onDiscard() }
    }

    /// Starts recording at once, hidden, and reveals it once `key` has
    /// stayed down, alone, for the hold delay.
    private func beginModifierHold(_ key: Int) {
        modifierHold?.cancel()
        modifierStartedRecording = false
        onStartQuietly()
        modifierHold = Task { [weak self] in
            try? await Task.sleep(for: Self.modifierHoldDelay)
            guard !Task.isCancelled, let self, pendingModifier == key else { return }
            modifierStartedRecording = true
            onReveal()
        }
    }

    /// Stops waiting for the hold delay.
    /// - Returns: Whether the hold had already started a recording.
    private func endModifierHold() -> Bool {
        modifierHold?.cancel()
        modifierHold = nil
        defer { modifierStartedRecording = false }
        return modifierStartedRecording
    }

    private func mouseDown(_ input: Input) -> Bool {
        guard store.action(for: .mouse(button: input.button)) == .mouse else { return false }
        let wasRecording = isRecording()
        if !wasRecording { onStart() }
        mousePress = (ProcessInfo.processInfo.systemUptime, !wasRecording)
        return true
    }

    private func mouseUp(_ input: Input) -> Bool {
        guard store.action(for: .mouse(button: input.button)) == .mouse else { return false }
        if let press = mousePress {
            mousePress = nil
            // A tap that started the recording leaves it running until the
            // next tap. A hold, or a tap during a recording, ends it.
            let wasHeld = ProcessInfo.processInfo.systemUptime - press.time >= Self.holdThreshold
            if wasHeld || !press.startedRecording {
                onFinish(false)
            }
        }
        return true
    }
}
