//
//  ShortcutTestView.swift
//  FlashWhisper
//

import SwiftUI

/// Practice locally. No audio or text leaves this view or goes into history.
struct ShortcutTestView: View {
    var onContinue: () -> Void

    @Environment(SpeechModelManager.self) private var models
    @State private var recorder = MicrophoneRecorder()
    @State private var listening = false
    /// The shortcut was tapped, so it goes on until the next tap.
    @State private var isHandsFree = false
    @State private var testTask: Task<Void, Never>?
    @State private var sample = ""
    /// The shortcut was held while there was no model to transcribe with.
    @State private var isShortcutTested = false
    @State private var problem: String?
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
            title: Text("Try dictation"), instruction: instruction,
            waiting: waiting, skipTitle: "Skip shortcut test",
            isDone: (!sample.isEmpty || isWithoutModel && isShortcutTested) && !isCapturing && !listening && testTask == nil, onContinue: onContinue
        ) {
            progress
                .padding(.bottom, 16)
            KeyboardView(
                shortcut: shortcut, isPressed: press.isDown, isInviting: sample.isEmpty && !isCapturing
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
        .onAppear {
            press.watch(store)
            models.preloadSelectedModel()
        }
        .onChange(of: press.isDown) { _, down in
            if down { startTrial() } else { released() }
        }
        .onDisappear {
            cancelTrial()
            press.stop()
            stopCapturing()
        }
        .onChange(of: shortcut) {
            cancelTrial()
            press.reset()
            isShortcutTested = false
        }
        .onChange(of: store.capturingAction) { _, action in
            guard action == .pushToTalk else {
                capture.end()
                return
            }
            cancelTrial()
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
            cancelTrial()
            press.release()
            stopCapturing()
        }
        // It may have been changed in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fnKeyUse = .current
        }
    }

    private var instruction: Text {
        guard let shortcut else { return Text("Choose a shortcut to hold while you dictate.") }
        if isWithoutModel {
            return Text("Hold \(shortcut.label) and release it to test the shortcut.\nYou can dictate once the model is ready.")
        }
        if store.tapsToDictate {
            return Text("Hold \(shortcut.label), say a sentence and release.\nOr tap to start and stop. This test is not saved.")
        }
        return Text("Hold \(shortcut.label), say a sentence and release.\nThis test is not saved.")
    }

    private var waiting: Text {
        if testTask != nil { return Text("Transcribing…") }
        if listening, isHandsFree, let shortcut { return Text("Listening… Tap \(shortcut.label) when done.") }
        if listening { return Text("Listening… Release when done.") }
        if let shortcut {
            return store.tapsToDictate && !isWithoutModel
                ? Text("Hold or tap \(shortcut.label)") : Text("Press and hold \(shortcut.label)")
        }
        return Text("Choose a shortcut")
    }

    /// It can still be on its way here.
    private var isWithoutModel: Bool { models.selectedModel == nil }

    private var progress: some View {
        Text(verbatim: problem ?? (isWithoutModel && isShortcutTested ? String(localized: "The shortcut works.") : sample))
            .foregroundStyle(problem == nil ? Color.white : .orange)
            .lineLimit(2).frame(height: 36)
    }

    private func startTrial() {
        // Tapped before: this press ends it, once it is let go of.
        guard testTask == nil, !listening, MicrophoneAccess.isGranted else { return }
        sample = ""
        problem = nil
        isHandsFree = false
        do {
            let uid = UserDefaults.standard.string(forKey: SettingsKey.microphoneUID) ?? ""
            try recorder.start(device: AudioDevices.device(withUID: uid) ?? AudioDevices.defaultDevice(.input))
            listening = true
        } catch {
            problem = error.localizedDescription
        }
    }

    private func cancelTrial() {
        if listening { _ = recorder.stop() }
        listening = false
        isHandsFree = false
        testTask?.cancel()
        testTask = nil
    }

    /// A tap goes on without the key, as it does when dictating.
    private func released() {
        guard listening else { return }
        if press.wasTooShort, !isHandsFree, store.tapsToDictate, !isWithoutModel {
            isHandsFree = true
        } else {
            endTrial()
        }
    }

    private func endTrial() {
        let isTap = press.wasTooShort && !isHandsFree && !store.tapsToDictate
        listening = false
        isHandsFree = false
        let recording = recorder.stop()
        guard !isWithoutModel || isTap else {
            isShortcutTested = true
            return
        }
        guard !isTap, !recording.samples.isEmpty, recording.sampleRate > 0 else {
            problem = String(localized: "Hold the shortcut a little longer.")
            return
        }
        testTask = Task {
            defer { testTask = nil }
            do {
                let transcript = try await models.transcribe(
                    .samples(recording.samples, sampleRate: recording.sampleRate),
                    options: TranscriptionOptions(language: UserDefaults.standard.spokenLanguage)
                )
                guard !Task.isCancelled else { return }
                sample = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if sample.isEmpty { problem = String(localized: "No speech detected. Try again.") }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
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
    private(set) var canRelease = false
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
        wasTooShort = false
    }

    func release() {
        holding?.cancel()
        holding = nil
        isDown = false
        canRelease = false
    }

    /// - Returns: `true` to keep the event from the window, which would beep.
    private func handle(_ event: NSEvent, for shortcut: Shortcut) -> Bool {
        let key = Int(event.keyCode)
        let modifiers = ShortcutModifiers(event.modifierFlags)
        switch (shortcut, event.type) {
        case (.modifier(let target), .flagsChanged):
            // On its own, as when dictating.
            let pressed = Shortcut.pressedModifierKeys(in: UInt64(event.modifierFlags.rawValue))
            if key != target || !pressed.isSubset(of: [target]) {
                // A chord or a second modifier cancels this attempt.
                release()
            } else if pressed.contains(target) {
                down()
            } else {
                up()
            }
            return false
        case (.modifier, .keyDown):
            // Used with another key, so it was a modifier after all.
            release()
            return false
        case (.key(let target, let needed), .keyDown) where key == target && modifiers == needed:
            if !event.isARepeat { down() }
            return true
        case (.key, .keyDown):
            release()
            return false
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
        wasTooShort = false
        isDown = true
        holding = Task { [weak self] in
            try? await Task.sleep(for: Self.holdTime)
            guard !Task.isCancelled, let self else { return }
            canRelease = true
        }
    }

    private func up() {
        guard isDown else { return }
        let valid = canRelease
        release()
        wasTooShort = !valid
    }
}

#Preview {
    ZStack {
        OnboardingBackground()
        ShortcutTestView(onContinue: {})
    }
    .environment(SpeechModelManager(engines: [PreviewTranscriptionEngine(installed: ["preview/large"])]))
    .frame(width: 520, height: 660)
    .preferredColorScheme(.dark)
}
