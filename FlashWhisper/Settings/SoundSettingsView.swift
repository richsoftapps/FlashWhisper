//
//  SoundSettingsView.swift
//  FlashWhisper
//

import CoreAudio
import SwiftUI

/// The Sound pane: the microphone FlashWhisper records from, the sounds it
/// makes, how loud the Mac plays, and what happens to the Mac's own sound
/// while recording.
struct SoundSettingsView: View {
    @AppStorage(SettingsKey.soundEffectStyle) private var effectStyle: SoundEffectStyle = .simple
    @AppStorage(SettingsKey.soundEffectVolume) private var effectVolume = SettingsDefault.soundEffectVolume
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(SettingsKey.soundWhileRecording) private var soundWhileRecording: SoundWhileRecording = .keepPlaying
    @AppStorage(SettingsKey.boostMicrophoneVolume) private var boostsMicrophone = false

    @State private var microphones: [AudioDevices.Microphone] = []
    @State private var levels = MicrophoneLevelMonitor()
    /// The microphone's own volume, or `nil` if it has none to set.
    @State private var inputVolume: Float?
    /// The volume of the Mac's sound output, or `nil` if it has none to set.
    @State private var outputVolume: Float?

    /// The microphone recordings come from: the chosen one if it is
    /// connected, or else the system's.
    private var microphone: AudioDeviceID? {
        AudioDevices.device(withUID: microphoneUID) ?? AudioDevices.defaultDevice(.input)
    }

    var body: some View {
        VStack(spacing: settingsSectionSpacing) {
            SettingsSection(title: "Microphone") {
                MicrophoneList(
                    microphones: microphones,
                    defaultName: AudioDevices.defaultDevice(.input).flatMap(AudioDevices.name(of:)),
                    selection: $microphoneUID
                )
                SettingsRow(title: "Input volume") {
                    Slider(
                        value: Binding { Double(inputVolume ?? 0) } set: { volume in
                            guard let microphone, AudioDevices.setVolume(Float(volume), of: microphone, .input) else { return }
                            inputVolume = Float(volume)
                        },
                        in: 0...1
                    ) {
                        Text("Input volume")
                    } minimumValueLabel: {
                        Image(systemName: "microphone")
                    } maximumValueLabel: {
                        Image(systemName: "microphone.fill")
                    }
                    .labelsHidden()
                    .foregroundStyle(.secondary)
                    .frame(width: 260)
                    // Many USB microphones have no volume of their own.
                    .disabled(inputVolume == nil)
                    .help(inputVolume == nil ? "This microphone has no volume to set." : "")
                }
                SettingsRow(title: "Input level") {
                    InputLevelMeter(level: levels.level)
                        .frame(width: 260)
                }
            }

            SettingsSection(title: "Start and stop sounds") {
                SettingsRow(title: "Style") {
                    // Set through the binding, so that only a choice made
                    // here plays: it is chosen by ear.
                    Picker("Sound effects", selection: Binding { effectStyle } set: { style in
                        effectStyle = style
                        SoundEffects.shared.play(.start, style: style)
                    }) {
                        ForEach(SoundEffectStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if effectStyle != .off {
                    SettingsRow(title: "Volume") {
                        Slider(value: $effectVolume, in: 0...1) {
                            Text("Volume")
                        } minimumValueLabel: {
                            Image(systemName: "speaker.fill")
                        } maximumValueLabel: {
                            Image(systemName: "speaker.wave.3.fill")
                        } onEditingChanged: { isEditing in
                            if !isEditing { SoundEffects.shared.play(.start) }
                        }
                        .labelsHidden()
                        .foregroundStyle(.secondary)
                        .frame(width: 260)
                    }
                }
            }

            SettingsSection(title: "Output") {
                SettingsRow(title: "Output volume") {
                    Slider(
                        value: Binding { Double(outputVolume ?? 0) } set: { volume in
                            guard let output = AudioDevices.defaultDevice(.output),
                                  AudioDevices.setVolume(Float(volume), of: output, .output) else { return }
                            outputVolume = Float(volume)
                        },
                        in: 0...1
                    ) {
                        Text("Output volume")
                    } minimumValueLabel: {
                        Image(systemName: "speaker.fill")
                    } maximumValueLabel: {
                        Image(systemName: "speaker.wave.3.fill")
                    }
                    .labelsHidden()
                    .foregroundStyle(.secondary)
                    .frame(width: 260)
                    // HDMI and some other outputs have no volume of their own.
                    .disabled(outputVolume == nil)
                    .help(outputVolume == nil ? "This output has no volume to set." : "")
                }
            }

            SettingsSection(
                title: "While recording",
                footer: soundWhileRecording == .pause
                    ? "Pause presses the Play/Pause key when sound is playing as a recording starts, and again when it ends."
                    : nil
            ) {
                SettingsRow(title: "Other sound on this Mac") {
                    Picker("Other sound on this Mac", selection: $soundWhileRecording) {
                        ForEach(SoundWhileRecording.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbolName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsToggle(
                    title: "Turn microphone volume all the way up",
                    help: "Turns the microphone's input volume all the way up while recording, and back afterwards. Has no effect on microphones without a volume of their own.",
                    isOn: $boostsMicrophone
                )
            }
        }
        // Read when the pane opens: microphones come and go.
        .task {
            microphones = AudioDevices.microphones()
            outputVolume = AudioDevices.defaultDevice(.output).flatMap { AudioDevices.volume(of: $0, .output) }
        }
        // Follows the chosen microphone for as long as the pane is open.
        .task(id: microphoneUID) {
            inputVolume = microphone.flatMap { AudioDevices.volume(of: $0, .input) }
            levels.start(device: microphone)
        }
        .onDisappear { levels.stop() }
    }
}

/// The microphones as a list with how each is connected, as in the system's
/// Sound settings. The first row follows whatever the system uses.
private struct MicrophoneList: View {
    let microphones: [AudioDevices.Microphone]
    /// Name of the microphone the system records from by default.
    let defaultName: String?
    @Binding var selection: String

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Type").frame(width: 120, alignment: .leading)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            Divider()
            row(uid: "", name: Text("System Default"), type: defaultName ?? "")
            ForEach(microphones) { microphone in
                row(uid: microphone.uid, name: Text(verbatim: microphone.name), type: microphone.type)
            }
            // Chosen earlier and unplugged since: recording uses the
            // system's microphone until it is back.
            if !selection.isEmpty, !microphones.contains(where: { $0.uid == selection }) {
                row(uid: selection, name: Text("Not Connected"), type: "")
            }
        }
        // Follows the card's corners where it touches them.
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14))
    }

    private func row(uid: String, name: Text, type: String) -> some View {
        let isSelected = selection == uid
        return Button {
            selection = uid
        } label: {
            HStack {
                name.frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: type)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: 120, alignment: .leading)
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(isSelected ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A row of bars that light up with the microphone's level, as in the
/// system's Sound settings.
private struct InputLevelMeter: View {
    /// From 0 to 1.
    let level: Float

    private static let barCount = 15

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.barCount, id: \.self) { bar in
                Capsule()
                    .fill(bar < litBars ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.12)))
                    .frame(width: 5, height: 14)
                    .frame(maxWidth: .infinity)
            }
        }
        .animation(.linear(duration: 0.08), value: litBars)
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue(Text(Double(level), format: .percent.precision(.fractionLength(0))))
    }

    private var litBars: Int {
        Int((level * Float(Self.barCount)).rounded())
    }
}

#Preview {
    SoundSettingsView()
        .padding()
        .frame(width: 620)
}
