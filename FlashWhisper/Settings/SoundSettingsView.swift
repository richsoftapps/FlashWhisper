//
//  SoundSettingsView.swift
//  FlashWhisper
//

import CoreAudio
import SwiftUI

/// The Sound pane: the microphone FlashWhisper records from, how loud the
/// Mac plays, and what happens to the Mac's own sound while recording.
struct SoundSettingsView: View {
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(SettingsKey.soundWhileRecording) private var soundWhileRecording: SoundWhileRecording = .keepPlaying
    @AppStorage(SettingsKey.boostMicrophoneVolume) private var boostsMicrophone = false

    @State private var microphones: [AudioDevices.Microphone] = []
    @State private var showsBoostHelp = false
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Input")
                .font(.callout.weight(.semibold))
                .padding(.leading, 2)

            MicrophoneList(
                microphones: microphones,
                defaultName: AudioDevices.defaultDevice(.input).flatMap(AudioDevices.name(of:)),
                selection: $microphoneUID
            )

            SoundSettingsCard {
                SoundSettingsRow(title: "Input volume") {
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
                Divider().padding(.horizontal, 16)
                SoundSettingsRow(title: "Input level") {
                    InputLevelMeter(level: levels.level)
                        .frame(width: 260)
                }
            }

            Text("Output")
                .font(.callout.weight(.semibold))
                .padding(.top, 12)
                .padding(.leading, 2)

            SoundSettingsCard {
                SoundSettingsRow(title: "Output volume") {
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

            Text("While Recording")
                .font(.callout.weight(.semibold))
                .padding(.top, 12)
                .padding(.leading, 2)

            SoundSettingsCard {
                SoundSettingsRow(title: "Sound while recording") {
                    Picker("Sound while recording", selection: $soundWhileRecording) {
                        ForEach(SoundWhileRecording.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbolName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider().padding(.horizontal, 16)
                SoundSettingsRow {
                    HStack(spacing: 6) {
                        Text("Automatically increase microphone volume")
                            .font(.callout.weight(.medium))
                        Button {
                            showsBoostHelp = true
                        } label: {
                            Image(systemName: "questionmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("About this setting")
                        .popover(isPresented: $showsBoostHelp, arrowEdge: .bottom) {
                            Text("Turns the microphone's input volume all the way up while recording, and back afterwards. Has no effect on microphones without a volume of their own.")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(14)
                                .frame(width: 300)
                        }
                    }
                } control: {
                    Toggle("Automatically increase microphone volume", isOn: $boostsMicrophone)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            if soundWhileRecording == .pause {
                Text("Pause presses the Play/Pause key when sound is playing as a recording starts, and again when it ends.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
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
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
        }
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

private struct SoundSettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
            }
    }
}

/// A label on the left and its control on the right.
private struct SoundSettingsRow<Title: View, Control: View>: View {
    @ViewBuilder var title: Title
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            title
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

extension SoundSettingsRow where Title == Text {
    init(title: LocalizedStringKey, @ViewBuilder control: () -> Control) {
        self.init(title: { Text(title).font(.callout.weight(.medium)) }, control: control)
    }
}

#Preview {
    SoundSettingsView()
        .padding()
        .frame(width: 620)
}
