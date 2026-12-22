//
//  HomeActions.swift
//  FlashWhisper
//

import SwiftUI

/// The strip at the top of Home: how to dictate, which is done from other
/// apps, and the buttons for what is done from here.
struct HomeActions: View {
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        HStack(spacing: 8) {
            DictationHint()
            Spacer(minLength: 12)
            RecordButton()
            Button { navigation.importFiles() } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .help("Import audio or video files (⌘O). You can also drop them on the window.")
        }
        .controlSize(.large)
        .lineLimit(1)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .cardBackground()
    }
}

/// Starts recording the microphone, and while it records shows for how long
/// and stops it.
private struct RecordButton: View {
    @Environment(VoiceRecordingController.self) private var recording
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        Button {
            Task { await recording.toggle() }
        } label: {
            switch recording.phase {
            case .idle, .starting:
                Label {
                    Text("Record")
                } icon: {
                    Image(systemName: "record.circle").foregroundStyle(.red)
                }
            case .recording:
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                    RecordingTime(recording: recording)
                }
                .foregroundStyle(.red)
            case .saving:
                Text("Saving…")
            }
        }
        .disabled(recording.isBusy)
        .help(help)
        .accessibilityLabel(recording.isRecording ? "Stop Recording" : "Record")
    }

    private var help: LocalizedStringKey {
        if recording.isRecording { return "Stop and transcribe the recording" }
        guard let shortcut = shortcuts.shortcut(for: .toggleRecording) else {
            return "Record the microphone, and transcribe it when you stop"
        }
        return "Record the microphone, and transcribe it when you stop (\(shortcut.label))"
    }
}
