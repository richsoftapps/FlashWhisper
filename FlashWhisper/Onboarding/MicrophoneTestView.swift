//
//  MicrophoneTestView.swift
//  FlashWhisper
//

import Accelerate
import SwiftUI

/// Onboarding step: say something and see it move, or choose another microphone.
struct MicrophoneTestView: View {
    var onContinue: () -> Void

    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""
    @State private var test = MicrophoneTest()
    @State private var isChoosing = false
    @State private var retry = 0

    var body: some View {
        let microphones = ConnectedMicrophones.shared
        OnboardingTestPage(
            title: Text("Test your microphone"),
            instruction: Text("Say a few words and watch the waveform move.\nNothing is saved."),
            waiting: test.statusLabel,
            skipTitle: "Skip mic test",
            isDone: test.hasHeardVoice,
            onContinue: onContinue
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    microphoneButton(name: microphones.nameInUse(for: microphoneUID))
                    Spacer()
                    if test.hasHeardVoice {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(OnboardingStyle.accent)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: 18)
                MirroredWaveform(levels: test.levels)
                    .frame(height: 56)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(test.hasHeardVoice ? OnboardingStyle.accent.opacity(0.5) : .white.opacity(0.1))
            }
            .animation(.spring(duration: 0.4, bounce: 0.4), value: test.hasHeardVoice)

            HStack(spacing: 6) {
                if let hint = test.hint {
                    Text(hint)
                        .foregroundStyle(.white.opacity(0.72))
                    Button("Try again") { retry += 1 }
                        .buttonStyle(.link)
                        .fixedSize()
                }
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .frame(height: 32)
            .padding(.top, 8)
        }
        .task(id: [microphoneUID, microphones.defaultName ?? "", String(retry)] + microphones.all.map(\.uid)) {
            await test.run(microphoneUID: microphoneUID)
        }
    }

    private func microphoneButton(name: String) -> some View {
        Button { isChoosing.toggle() } label: {
            HStack(spacing: 5) {
                Text(verbatim: name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .opacity(0.7)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.65))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Microphone")
        .accessibilityValue(Text(verbatim: name))
        .appPopover(isPresented: $isChoosing) {
            MicrophoneChooser(selection: $microphoneUID) { isChoosing = false }
        }
    }
}

/// The microphones as a list with what each looks like.
private struct MicrophoneChooser: View {
    @Binding var selection: String
    var onClose: () -> Void

    var body: some View {
        let microphones = ConnectedMicrophones.shared
        // One that was unplugged is not used: the system's is.
        let current = microphones.isDisconnected(selection) ? "" : selection
        VStack(alignment: .leading, spacing: 2) {
            row(Text("Use system default"), symbolName: "speaker.wave.2.fill", isSelected: current.isEmpty) {
                selection = ""
            }
            ForEach(microphones.all) { microphone in
                row(
                    Text(verbatim: microphone.name), symbolName: microphone.symbolName,
                    isSelected: current == microphone.uid
                ) {
                    selection = microphone.uid
                }
            }
            Divider().padding(.vertical, 4)
            row(Text("Sound settings…"), symbolName: "gearshape.fill", isSelected: false) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")!)
            }
        }
        .padding(8)
        .frame(width: 260)
    }

    private func row(
        _ title: Text, symbolName: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        ChooserRow(title: title, symbolName: symbolName, isSelected: isSelected) {
            action()
            onClose()
        }
    }
}

private struct ChooserRow: View {
    let title: Text
    let symbolName: String
    let isSelected: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbolName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .frame(width: 22, height: 22)
                    .background(isSelected ? AnyShapeStyle(.blue) : AnyShapeStyle(.primary.opacity(0.08)), in: Circle())
                title
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.primary.opacity(isHovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Start the selected microphone off the main thread. Only RMS levels leave
/// the input callback, never the audio itself.
private actor TestMicrophoneInput {
    private var queue: MicrophoneInputQueue?

    func start(uid: String, receive: @escaping @Sendable (Float, TimeInterval) -> Void) throws {
        guard let device = AudioDevices.device(withUID: uid) ?? AudioDevices.defaultDevice(.input),
              let deviceUID = AudioDevices.uid(of: device) else {
            throw MicrophoneRecorder.RecorderError.noInputDevice
        }
        let rate = AudioDevices.sampleRate(of: device) ?? 16_000
        guard rate.isFinite, rate > 0 else { throw MicrophoneRecorder.RecorderError.noInputDevice }
        queue = try MicrophoneInputQueue(uid: deviceUID, sampleRate: rate) { frames in
            guard let base = frames.baseAddress, !frames.isEmpty else { return true }
            var rms: Float = 0
            vDSP_rmsqv(base, 1, &rms, vDSP_Length(frames.count))
            receive(rms, Double(frames.count) / rate)
            return true
        }
    }

    func stop() { queue = nil }
}

/// Count actual sound from the first buffer. A delayed start or a missing
/// callback must not turn a single click into a successful test.
struct MicrophoneTestSignal {
    private var floor: Float = -64
    private var audibleTime: TimeInterval = 0
    private(set) var level: Float = 0
    var heard: Bool { audibleTime >= 0.16 }

    mutating func receive(rms: Float, duration: TimeInterval) {
        let db = 20 * log10(max(rms, 1e-6))
        let target = min(1, max(0, (db + 65) / 55))
        level = max(target, level * 0.8)
        if db > max(-55, floor + 7) {
            audibleTime += duration
        } else if !heard {
            audibleTime = max(0, audibleTime - duration * 0.5)
        }
        // Follow quieter input quickly. Never calibrate away the first word.
        floor = max(-65, min(db, floor + 0.05 * (db - floor)))
    }
}

@Observable
final class MicrophoneTest {
    private(set) var levels = [Float](repeating: 0, count: MirroredWaveform.reach)
    private(set) var hasHeardVoice = false
    private(set) var hint: LocalizedStringKey?
    private var isListening = false
    @ObservationIgnored private var signal = MicrophoneTestSignal()
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var lastInput: ContinuousClock.Instant?

    var statusLabel: Text {
        if hint != nil && !isListening { return Text("No microphone input") }
        return isListening ? Text("Listening…") : Text("Starting microphone…")
    }

    func run(microphoneUID: String) async {
        guard !Task.isCancelled else { return }
        let input = TestMicrophoneInput()
        levels = levels.map { _ in 0 }
        hasHeardVoice = false
        hint = nil
        isListening = false

        // A device can still be changing format immediately after permission
        // is granted. Retry once if it fails to open or delivers only zeros.
        for attempt in 0...1 {
            guard !Task.isCancelled else { return }
            guard MicrophoneAccess.isGranted else {
                hint = "Allow microphone access in System Settings."
                return
            }
            let id = UUID()
            session = id
            signal = MicrophoneTestSignal()
            lastInput = nil
            do {
                try await input.start(uid: microphoneUID) { [weak self] rms, duration in
                    Task { @MainActor [weak self] in
                        guard let self, self.session == id else { return }
                        self.receive(rms: rms, duration: duration)
                    }
                }
                let start = ContinuousClock.now
                while !Task.isCancelled, session == id {
                    try await Task.sleep(for: .milliseconds(150))
                    let now = ContinuousClock.now
                    if now - (lastInput ?? start) > .milliseconds(1200) { break }
                    if !hasHeardVoice, hint == nil, now - start >= .seconds(5) {
                        hint = "Speak closer or choose another microphone."
                    }
                }
            } catch is CancellationError {
                // Stop only this attempt, never the newly selected microphone.
            } catch {
                ErrorLog.record(error, in: "Microphone test")
            }
            if session == id { session = nil }
            await input.stop()
            guard !Task.isCancelled, !hasHeardVoice else { return }
            isListening = false
            if attempt == 0 { try? await Task.sleep(for: .milliseconds(200)) }
        }
        hint = "Check the input volume or choose another microphone."
    }

    private func receive(rms: Float, duration: TimeInterval) {
        if rms > 0 || lastInput != nil {
            lastInput = .now
            if !isListening { isListening = true }
        }
        signal.receive(rms: rms, duration: duration)
        if !hasHeardVoice, signal.heard {
            hasHeardVoice = true
            hint = nil
        }
        levels.removeLast()
        levels.insert(signal.level, at: 0)
    }
}

/// Loudness as bars that start in the middle and run out to both ends.
/// Silence shows as a dotted line.
private struct MirroredWaveform: View {
    /// Newest first.
    let levels: [Float]

    /// How many bars there are from the middle to either end.
    static let reach = 48

    var body: some View {
        Canvas { context, size in
            let last = Self.reach - 1
            let pitch = size.width / CGFloat(last * 2 + 1)
            for bar in -last...last {
                let distance = abs(bar)
                let level = distance < levels.count ? CGFloat(levels[distance]) : 0
                let position = Double(distance) / Double(last)
                let taper = 1 - position * position
                // A voice has more texture than its loudness alone.
                let texture = 0.78 + 0.22 * sin(Double(bar) * 2.4)
                let height = 2 + level * taper * texture * (size.height - 2)
                let rect = CGRect(
                    x: size.width / 2 + CGFloat(bar) * pitch - 1, y: (size.height - height) / 2,
                    width: 2, height: height
                )
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1),
                    with: .color(.white.opacity(0.5 + 0.45 * min(1, level * 3)))
                )
            }
        }
    }
}

#Preview {
    ZStack {
        OnboardingBackground()
        MicrophoneTestView(onContinue: {})
    }
    .frame(width: 520, height: 660)
    .preferredColorScheme(.dark)
}
