//
//  ShortcutMonitor.swift
//  FlashWhisper
//

import AppKit

/// Watches the keyboard and mouse system-wide for the shortcuts, which
/// are for dictation except the one that starts and stops a recording.
///
/// Uses an event tap, which only exists once the app has Accessibility
/// access. Unlike an event monitor it can keep a shortcut from also reaching
/// the app in front, so ⌥Space does not type a space there. A modifier key on
/// its own (fn, Left ⌥) is only observed: macOS still does whatever it does
/// with that key.
final class ShortcutMonitor {
    /// Whether a dictation is running, which decides what a shortcut does.
    var isRecording: () -> Bool = { false }
    /// Whether what was said is being turned into text, which can be cancelled too.
    var isTranscribing: () -> Bool = { false }
    /// Whether a short press of push-to-talk leaves the dictation running
    /// until the next one, as with the mouse.
    var tapsToDictate: () -> Bool = { true }
    var onStart: (_ action: ShortcutAction) -> Void = { _ in }
    /// `send` is true when the text should be followed by Return.
    var onFinish: (_ send: Bool) -> Void = { _ in }
    var onCancel: () -> Void = {}
    /// Push-to-talk was only tapped, so the dictation goes on without it.
    var onHandsFree: () -> Void = {}
    /// Starts or stops a recording, which has nothing to do with dictation.
    var onToggleRecording: () -> Void = {}
    /// Types the last dictation again.
    var onPasteLast: () -> Void = {}

    /// What the tap reads from an event before handing it over.
    nonisolated struct Input: Sendable {
        var type: CGEventType
        var keyCode: Int
        var flags: UInt64
        var button: Int
        var isRepeat: Bool
    }

    /// Holding the shortcut at least this long makes it push-to-talk. Anything
    /// shorter is a tap.
    private static let holdThreshold: TimeInterval = 0.4

    /// Seconds on a clock that only goes forward.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private let store: ShortcutStore
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var ownerExit: DispatchSourceProcess?

    /// The key of a push-to-talk key shortcut that is being held, and when it
    /// started a recording, if it did.
    private var heldKey: (key: Int, started: TimeInterval?)?
    /// The recording was started with a tap of push-to-talk. The next press ends it.
    private var isHandsFree = false
    /// Another key pressed this soon after a modifier means a key combination
    /// (fn-arrow, ⌥E…). Later than that the user is talking, and brushing
    /// against a key must not cost them what they said.
    static let combinationTime: TimeInterval = 1

    /// A modifier key that went down on its own, and when.
    private var pendingModifier: (key: Int, action: ShortcutAction, time: TimeInterval, startedRecording: Bool)?
    /// Whether the held modifier can only be meant for dictating.
    private var isSurelyTalking: Bool {
        guard let pendingModifier, pendingModifier.startedRecording, isRecording() else { return false }
        return now() - pendingModifier.time >= Self.combinationTime
    }
    /// When the mouse shortcut went down, and whether that started a recording.
    private var mousePress: (time: TimeInterval, startedRecording: Bool)?

    init(store: ShortcutStore = .shared) {
        self.store = store
    }

    /// Starts watching. Safe to call again, for example after Accessibility
    /// access has been granted.
    func start() {
        guard ownerExit == nil else { return }
        start(excluding: nil)
    }

    private func start(excluding exitedPID: pid_t?) {
        if let tap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            // A tap that lost Accessibility access stays switched off, even
            // after access is given back: only a new one works again.
            if CGEvent.tapIsEnabled(tap: tap) { return }
        }
        stop()

        // Debug and Release can run side by side. Modifier events reach every
        // tap, so only the first copy should listen for dictation shortcuts.
        // Watch the process directly. Repeated activation must not tear down
        // a KVO observation on an NSRunningApplication that is exiting.
        if let pid = Self.earlierInstancePID(excluding: exitedPID) {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self, self.ownerExit?.handle == pid else { return }
                // AppKit can still list the owner during its exit notification.
                self.start(excluding: pid)
            }
            ownerExit = source
            source.activate()
            return
        }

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

    private static func earlierInstancePID(excluding exitedPID: pid_t?) -> pid_t? {
        let current = NSRunningApplication.current
        guard let id = current.bundleIdentifier else { return nil }
        let launched = (current.launchDate ?? .distantPast, current.processIdentifier)
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            $0.processIdentifier > 0 && $0.processIdentifier != exitedPID && !$0.isTerminated
                && ($0.launchDate ?? .distantPast, $0.processIdentifier) < launched
        }?.processIdentifier
    }

    func stop() {
        ownerExit?.cancel()
        ownerExit = nil
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        interruptPendingModifier()
        reset()
    }

    private func reset() {
        heldKey = nil
        pendingModifier = nil
        mousePress = nil
        isHandsFree = false
    }

    // MARK: Events

    /// - Returns: `true` to keep the event from every other app.
    func handle(_ input: Input) -> Bool {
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
            interruptPendingModifier()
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
        if action == nil, let pendingModifier, let key = Shortcut.modifierKeys[pendingModifier.key] {
            action = store.action(for: .key(keyCode: input.keyCode, modifiers: modifiers.subtracting(key.modifiers)))
        }

        switch action {
        case .cancelRecording where isRecording() || isTranscribing():
            // Held down, it must not go on to what was said before.
            guard !input.isRepeat else { return true }
            reset()
            onCancel()
            return true
        case .send where isRecording():
            reset()
            onFinish(true)
            return true
        case .toggleRecording:
            if !input.isRepeat {
                // Left ⌥ to talk followed by ⌥Space: the ⌥ was for this
                // shortcut, so the dictation it started is dropped.
                interruptPendingModifier()
                onToggleRecording()
            }
            return true
        case .pasteLast:
            if !input.isRepeat {
                interruptPendingModifier()
                onPasteLast()
            }
            return true
        case .pushToTalk:
            if !input.isRepeat {
                interruptPendingModifier()
                if isRecording() {
                    heldKey = (input.keyCode, nil)
                    if isHandsFree {
                        isHandsFree = false
                        onFinish(false)
                    }
                } else {
                    isHandsFree = false
                    onStart(.pushToTalk)
                    heldKey = (input.keyCode, isRecording() ? now() : nil)
                }
            }
            return true
        default:
            // Another key was used with the modifier, so it was a modifier
            // (fn-arrow, ⌥E…), not a request to dictate.
            if !isSurelyTalking { interruptPendingModifier() }
            return false
        }
    }

    private func keyUp(_ input: Input) -> Bool {
        guard let held = heldKey, input.keyCode == held.key else { return false }
        heldKey = nil
        // Letting go only ends what pressing it began.
        if let started = held.started { released(startedAt: started) }
        return true
    }

    /// Push-to-talk came back up: that ends the dictation, unless it was a tap.
    private func released(startedAt time: TimeInterval) {
        guard isRecording() else { return }
        if tapsToDictate(), now() - time < Self.holdThreshold {
            isHandsFree = true
            onHandsFree()
        } else {
            onFinish(false)
        }
    }

    private func flagsChanged(_ input: Input) {
        let key = input.keyCode
        guard Shortcut.modifierKeys[key] != nil else { return }
        let pressed = Shortcut.pressedModifierKeys(in: input.flags)

        if pressed.contains(key) {
            // Went down. It only counts while it is the one modifier held.
            guard pressed == [key], heldKey == nil, let action = store.action(for: .modifier(keyCode: key)) else {
                if !isSurelyTalking { interruptPendingModifier() }
                return
            }
            guard pendingModifier?.key != key else { return }
            var starts = false
            if action == .pushToTalk {
                if isRecording() {
                    // It may end a recording only if a tap of it started that.
                    guard isHandsFree else { return }
                } else {
                    isHandsFree = false
                    onStart(.pushToTalk)
                    guard isRecording() else { return }
                    starts = true
                }
            }
            pendingModifier = (key, action, now(), starts)
        } else if let pending = pendingModifier, pending.key == key {
            // Came back up, and was not part of a key combination.
            pendingModifier = nil
            switch pending.action {
            case .pushToTalk:
                if pending.startedRecording {
                    released(startedAt: pending.time)
                } else if isRecording(), isHandsFree {
                    isHandsFree = false
                    onFinish(false)
                }
            case .toggleRecording: onToggleRecording()
            case .cancelRecording: if isRecording() || isTranscribing() { onCancel() }
            case .send: if isRecording() { onFinish(true) }
            case .pasteLast: onPasteLast()
            case .mouse: break
            }
        }
    }

    private func interruptPendingModifier() {
        // One that was to end a hands-free dictation leaves it running.
        let started = pendingModifier?.startedRecording == true
        pendingModifier = nil
        if started, isRecording() { onCancel() }
    }

    private func mouseDown(_ input: Input) -> Bool {
        guard store.action(for: .mouse(button: input.button)) == .mouse else { return false }
        let wasRecording = isRecording()
        if !wasRecording {
            isHandsFree = false
            onStart(.mouse)
        }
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
