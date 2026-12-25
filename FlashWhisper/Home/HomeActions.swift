//
//  HomeActions.swift
//  FlashWhisper
//

import SwiftUI

/// The end of Home's header: recording the microphone, transcribing files, and
/// while a recording runs, the button that stops it.
///
/// Starting one is only an icon among the others: dictating is what the app is
/// mostly for.
struct HomeActions<Options: View>: View {
    /// Goes on the same glass as the buttons.
    @ViewBuilder var options: Options

    @Environment(AppNavigation.self) private var navigation
    @Environment(VoiceRecordingController.self) private var recording
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        let isUnderWay = recording.phase == .recording || recording.phase == .saving
        HStack(spacing: 8) {
            if isUnderWay {
                StopRecordingButton()
                    .controlSize(.large)
            }
            BarGroup {
                if !isUnderWay {
                    Button { Task { await recording.start() } } label: {
                        Image(systemName: "record.circle")
                    }
                    .disabled(recording.isBusy)
                    .barTip(
                        "Record Microphone", detail: "Transcribed when you stop. Record a call on the Meetings page.",
                        keys: shortcuts.shortcut(for: .toggleRecording)?.label
                    )
                }
                Button { navigation.importFiles() } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .barTip(
                    "Transcribe audio or video files", detail: "You can also drop them on the window.", keys: "⌘O"
                )
                options
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Shows for how long the microphone has been recorded, and stops it.
private struct StopRecordingButton: View {
    @Environment(VoiceRecordingController.self) private var recording

    var body: some View {
        Button {
            Task { await recording.stop() }
        } label: {
            if recording.isRecording {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                    RecordingTime(recording: recording)
                }
            } else {
                Text("Saving…")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(recording.isBusy)
        .help("Stop and transcribe the recording")
        .accessibilityLabel(recording.isRecording ? "Stop Recording" : "Saving…")
    }
}
