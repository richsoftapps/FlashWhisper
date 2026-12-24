//
//  StorageSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Storage pane: what is kept of dictations, recordings and meetings, and
/// for how long.
struct StorageSettingsView: View {
    @Environment(RecordingCleaner.self) private var cleaner
    @AppStorage(SettingsKey.dictationStorage) private var storage = DictationStorage.audioAndText
    @AppStorage(SettingsKey.discardMeetingAudio) private var discardMeetingAudio = false
    @AppStorage(SettingsKey.recordingRetention) private var retention = RecordingRetention.forever

    /// A shorter period waiting for the user to agree to what it deletes now.
    @State private var pendingRetention: PendingRetention?

    private struct PendingRetention {
        let retention: RecordingRetention
        let expiredCount: Int
    }

    var body: some View {
        VStack(spacing: settingsSectionSpacing) {
            SettingsSection {
                SettingsRow(title: "New dictations", detail: "Without a history, the last dictation cannot be pasted again.") {
                    Picker("New dictations", selection: $storage) {
                        Text("Text and audio").tag(DictationStorage.audioAndText)
                        Text("Text only").tag(DictationStorage.textOnly)
                        Text("No history").tag(DictationStorage.off)
                    }.labelsHidden().fixedSize()
                }
                SettingsToggle(
                    title: "Delete meeting audio once transcribed",
                    detail: "Keeps the text and bookmarks of new meetings. They cannot be played or transcribed again, even if no speech was found.",
                    isOn: $discardMeetingAudio
                )
                SettingsRow(
                    title: "Keep recordings for",
                    help: "How long the audio of dictations, recordings and meetings stays on this Mac. Older audio is deleted; the text stays in your history. Dictations without speech are deleted after 7 days. Files you imported and older recordings made on Home are not touched."
                ) {
                    Picker("Keep recordings for", selection: Binding { retention } set: { choose($0) }) {
                        ForEach(RecordingRetention.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
        .confirmationDialog(
            pendingRetention.map { Text("Delete \($0.expiredCount) older recordings?") } ?? Text(verbatim: ""),
            isPresented: Binding { pendingRetention != nil } set: { if !$0 { pendingRetention = nil } },
            presenting: pendingRetention
        ) { pending in
            Button("Delete", role: .destructive) {
                retention = pending.retention
                cleaner.sweep(for: pending.retention)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Their audio is older than this and is deleted now. The text stays in your history. This cannot be undone.")
        }
    }

    /// Asks first if the new period deletes something at once: a slip in a
    /// menu should not cost recordings.
    private func choose(_ new: RecordingRetention) {
        let expiredCount = cleaner.expiredCount(for: new)
        if expiredCount > 0 {
            pendingRetention = PendingRetention(retention: new, expiredCount: expiredCount)
        } else {
            retention = new
        }
    }
}
