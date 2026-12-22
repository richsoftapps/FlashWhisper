//
//  MicrophoneTestView.swift
//  FlashWhisper
//

import SwiftUI

/// Onboarding step: say something and see it move, or choose another microphone.
struct MicrophoneTestView: View {
    var onContinue: () -> Void

    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""
    @State private var test = MicrophoneTest()
    @State private var isChoosing = false

    var body: some View {
        let microphones = ConnectedMicrophones.shared
        OnboardingTestPage(
            title: Text("Say a few words.\nThe waveform should move as you speak."),
            waiting: Text("Waiting for sound…"),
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

            Text("Nothing heard yet. Try another microphone, or turn up its input volume in Sound settings.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, 14)
                // Keeps its place while hidden, so that nothing jumps.
                .opacity(test.isTakingLong ? 1 : 0)
                .accessibilityHidden(!test.isTakingLong)
                .animation(.easeInOut(duration: 0.3), value: test.isTakingLong)
        }
        // Starts over with another microphone: it is that one that has to work.
        // The system's can change too, and the chosen one come unplugged.
        .task(id: [microphoneUID, microphones.defaultName ?? ""] + microphones.all.map(\.uid)) {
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

/// Listens until it is stopped, and tells a voice from the noise of the room.
@Observable
final class MicrophoneTest {
    /// Recent loudness above the room's from 0 to 1, newest first.
    private(set) var levels = [Float](repeating: 0, count: MirroredWaveform.reach)
    private(set) var hasHeardVoice = false
    /// Nothing was heard for long enough to suggest what to do about it.
    private(set) var isTakingLong = false

    @ObservationIgnored private let monitor = MicrophoneLevelMonitor()

    private static let frame = Duration.milliseconds(25)
    /// A microphone's first sound can be a click, or silence that is not the room's.
    private static let settlingTime = Duration.milliseconds(500)
    private static let patience = Duration.seconds(8)
    /// How far above the room a voice is: a fifth of the meter is 10 dB.
    private static let voiceMargin: Float = 0.2
    /// How long it has to be heard in all: longer than a knock on the desk.
    private static let voiceTime = Duration.milliseconds(400)

    /// Listens to the microphone, or to the system's if that one is not
    /// connected, until the task is cancelled.
    func run(microphoneUID: String) async {
        levels = levels.map { _ in 0 }
        hasHeardVoice = false
        isTakingLong = false
        // Lets the step slide in first: starting a microphone, a Bluetooth
        // one above all, holds up the main thread.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }

        monitor.start(device: AudioDevices.device(withUID: microphoneUID) ?? AudioDevices.defaultDevice(.input))
        defer { monitor.stop() }

        let start = ContinuousClock.now
        var room: Float = 0
        var shown: Float = 0
        var voice = Duration.zero
        while !Task.isCancelled {
            let level = monitor.level
            let elapsed = ContinuousClock.now - start
            if elapsed < Self.settlingTime {
                room = level
            } else {
                // The quietest it has been, forgotten slowly.
                room = min(level, room + (level - room) * 0.003)
                if !hasHeardVoice {
                    if level - room > Self.voiceMargin { voice += Self.frame }
                    if voice >= Self.voiceTime {
                        hasHeardVoice = true
                        isTakingLong = false
                    } else if !isTakingLong, elapsed > Self.patience {
                        isTakingLong = true
                    }
                }
            }
            let target = min(max((level - room - 0.06) / 0.5, 0), 1)
            shown += (target - shown) * 0.45
            // Silence is a still line: nothing to redraw.
            if shown > 0.005 || levels.contains(where: { $0 > 0 }) {
                levels.removeLast()
                levels.insert(shown > 0.005 ? shown : 0, at: 0)
            }
            try? await Task.sleep(for: Self.frame)
        }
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
