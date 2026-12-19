//
//  SpeakerIdentificationSetting.swift
//  FlashWhisper
//

import SwiftUI

/// The same switch in both Dictation and Meetings.
struct SpeakerIdentificationSetting: View {
    @AppStorage(SettingsKey.identifySpeakersOnImport) private var identifiesSpeakers = false

    var body: some View {
        // The explanation sits under the title, inside the card, so that it
        // reads as part of this setting and not of the pane.
        Toggle(isOn: $identifiesSpeakers) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Identify Speakers Automatically")
                    .font(.callout.weight(.medium))
                Text("Labels who is speaking in dictations and imported files, in your history. Dictated text is still inserted at once, without labels. Needs a one-time download of about 190 MB.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .cardBackground()
    }
}

#Preview {
    SpeakerIdentificationSetting()
        .padding()
        .frame(width: 620)
}
