//
//  ShortcutTestView.swift
//  FlashWhisper
//

import SwiftUI

/// Onboarding step: hold the push-to-talk shortcut once, or choose another.
/// Nothing is recorded.
struct ShortcutTestView: View {
    var onContinue: () -> Void

    @State private var store = ShortcutStore.shared
    @State private var capture = ShortcutCapture()
    @State private var press = ShortcutPress()
    @State private var fnKeyUse = FnKeyUse.current
    /// The action that just lost its shortcut to this one.
    @State private var takenFrom: ShortcutAction?

    private var shortcut: Shortcut? { store.shortcut(for: .pushToTalk) }
    private var isCapturing: Bool { store.capturingAction == .pushToTalk }

    var body: some View {
        OnboardingTestPage(
            title: title, waiting: waiting, skipTitle: "Skip shortcut test",
            isDone: press.wasHeld && !isCapturing, onContinue: onContinue
        ) {
            KeyboardView(
                shortcut: shortcut, isPressed: press.isDown, isInviting: !press.wasHeld && !isCapturing
            )

            VStack(spacing: 10) {
                if isCapturing {
                    // Not a button: a click anywhere, here included, stops recording.
                    Text("Press the new shortcut…")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(OnboardingStyle.accent)
                } else {
                    Button { store.capturingAction = .pushToTalk } label: {
                        Text(shortcut == nil ? "Choose shortcut" : "Change shortcut")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                note
            }
            .frame(height: 74, alignment: .top)
            .padding(.top, 14)
        }
        .onAppear { press.watch(store) }
        .onDisappear {
            press.stop()
            stopCapturing()
        }
        .onChange(of: store.capturingAction) { _, action in
            guard action == .pushToTalk else {
                capture.end()
                return
            }
            press.reset()
            capture.begin(for: .pushToTalk) { shortcut in
                takenFrom = store.set(shortcut, for: .pushToTalk)
                store.capturingAction = nil
            } onCancel: {
                store.capturingAction = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            // The key coming back up goes to the other app.
            press.release()
            stopCapturing()
        }
        // It may have been changed in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fnKeyUse = .current
        }
    }

    private var title: Text {
        if let shortcut {
            Text("\(shortcut.label) is your dictation shortcut.\nPress and hold it.")
        } else {
            Text("You have no dictation shortcut.\nChoose a key to hold while you talk.")
        }
    }

    private var waiting: Text {
        if press.wasTooShort {
            Text("Hold it a little longer…")
        } else if let shortcut, !isCapturing {
            Text("Waiting for \(shortcut.label)…")
        } else {
            Text("Waiting for a shortcut…")
        }
    }

    /// What there is to know about the shortcut chosen, if anything.
    @ViewBuilder
    private var note: some View {
        if let takenFrom, let shortcut {
            Text("\(shortcut.label) was the shortcut for “\(Text(takenFrom.title))”, which now has none.")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if shortcut == .modifier(keyCode: Shortcut.fnKeyCode), fnKeyUse.isKnownConflict {
            VStack(spacing: 4) {
                Text("\(Text(fnKeyUse.warning)). Set “Press 🌐 key to” to “Do Nothing”.")
                    .foregroundStyle(.orange)
                Button("Open Keyboard Settings…") { NSWorkspace.shared.open(FnKeyUse.settingsURL) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.8))
                    .underline()
            }
            .font(.caption)
        }
    }

    private func stopCapturing() {
        store.capturingAction = nil
        capture.end()
    }
}

/// Watches for the push-to-talk shortcut being held, in this app only: the
/// shortcuts themselves are not on yet during onboarding.
@Observable
final class ShortcutPress {
    private(set) var isDown = false
    /// It has been held for long enough once.
    private(set) var wasHeld = false
    /// It was let go of too soon the last time.
    private(set) var wasTooShort = false

    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var holding: Task<Void, Never>?

    /// Long enough to tell a hold from a tap.
    private static let holdTime = Duration.milliseconds(300)

    func watch(_ store: ShortcutStore) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, store.capturingAction == nil, let shortcut = store.shortcut(for: .pushToTalk) else {
                return event
            }
            return handle(event, for: shortcut) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        release()
    }

    /// Forgets what was pressed, for another shortcut.
    func reset() {
        release()
        wasHeld = false
        wasTooShort = false
    }

    func release() {
        holding?.cancel()
        holding = nil
        isDown = false
    }

    /// - Returns: `true` to keep the event from the window, which would beep.
    private func handle(_ event: NSEvent, for shortcut: Shortcut) -> Bool {
        let key = Int(event.keyCode)
        let modifiers = ShortcutModifiers(event.modifierFlags)
        switch (shortcut, event.type) {
        case (.modifier(let target), .flagsChanged):
            // On its own, as when dictating.
            let pressed = Shortcut.pressedModifierKeys(in: UInt64(event.modifierFlags.rawValue))
            if pressed == [target] { down() } else { up() }
            return false
        case (.modifier, .keyDown):
            // Used with another key, so it was a modifier after all.
            release()
            return false
        case (.key(let target, let needed), .keyDown) where key == target && modifiers == needed:
            if !event.isARepeat { down() }
            return true
        case (.key(let target, _), .keyUp) where key == target && isDown:
            up()
            return true
        case (.key(_, let needed), .flagsChanged):
            // With ⌘ down the key coming back up may not be announced.
            if !modifiers.isSuperset(of: needed) { up() }
            return false
        default:
            return false
        }
    }

    private func down() {
        guard !isDown else { return }
        isDown = true
        holding = Task { [weak self] in
            try? await Task.sleep(for: Self.holdTime)
            guard !Task.isCancelled, let self else { return }
            wasHeld = true
            wasTooShort = false
        }
    }

    private func up() {
        guard isDown else { return }
        release()
        if !wasHeld { wasTooShort = true }
    }
}

#Preview {
    ZStack {
        OnboardingBackground()
        ShortcutTestView(onContinue: {})
    }
    .frame(width: 520, height: 660)
    .preferredColorScheme(.dark)
}
