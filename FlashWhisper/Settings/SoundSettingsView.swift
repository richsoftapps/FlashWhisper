//
//  SoundSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Sound pane: the sounds FlashWhisper makes, the microphone it records
/// from, and what happens to the Mac's own sound meanwhile.
struct SoundSettingsView: View {
    @AppStorage(SettingsKey.soundEffectStyle) private var style: SoundEffectStyle = .simple
    @AppStorage(SettingsKey.soundEffectVolume) private var volume = SettingsDefault.soundEffectVolume
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(SettingsKey.soundWhileRecording) private var soundWhileRecording: SoundWhileRecording = .keepPlaying
    @AppStorage(SettingsKey.boostMicrophoneVolume) private var boostsMicrophone = false

    @State private var microphones: [AudioDevices.Microphone] = []
    @State private var showsBoostHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SoundSettingsCard {
                SoundSettingsRow(title: "Sound effects") {
                    Picker("Sound effects", selection: $style) {
                        ForEach(SoundEffectStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    // Chosen by ear: play the one just picked.
                    .onChange(of: style) { _, style in
                        SoundEffects.shared.play(.start, style: style)
                    }
                }
                Divider().padding(.horizontal, 16)
                SoundSettingsRow(title: "Volume") {
                    Slider(value: $volume, in: 0...1) {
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
                    .disabled(style == .off)
                }
            }

            Text("Recording")
                .font(.callout.weight(.semibold))
                .padding(.top, 12)
                .padding(.leading, 2)

            SoundSettingsCard {
                SoundSettingsRow(title: "Microphone") {
                    Picker("Microphone", selection: $microphoneUID) {
                        Text("System Default").tag("")
                        Divider()
                        ForEach(microphones) { microphone in
                            Text(verbatim: microphone.name).tag(microphone.uid)
                        }
                        // Chosen earlier and unplugged since: recording uses
                        // the system's microphone until it is back.
                        if !microphoneUID.isEmpty, !microphones.contains(where: { $0.uid == microphoneUID }) {
                            Text("Not Connected").tag(microphoneUID)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider().padding(.horizontal, 16)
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
        .task { microphones = AudioDevices.microphones() }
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
