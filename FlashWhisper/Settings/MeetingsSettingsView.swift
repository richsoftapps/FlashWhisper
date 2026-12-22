//
//  MeetingsSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Meetings pane: what happens when a call starts, and whether a meeting
/// is transcribed while it runs.
struct MeetingsSettingsView: View {
    @AppStorage(SettingsKey.meetingDetection) private var detection = MeetingDetectionMode.ask
    @AppStorage(SettingsKey.meetingLiveTranscript) private var showsLiveTranscript = SettingsDefault.meetingLiveTranscript

    var body: some View {
        VStack(spacing: settingsSectionSpacing) {
            SettingsSection {
                SettingsRow(
                    title: "When a call starts",
                    help: "FlashWhisper notices when Zoom, Teams, FaceTime, Slack or a browser starts using the microphone. It only sees that the app is listening, and nothing of the call."
                ) {
                    Picker("When a call starts", selection: $detection) {
                        ForEach(MeetingDetectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsToggle(
                    title: "Live transcript",
                    help: "Shows what is being said while the meeting is recorded. The full transcript, with speakers, is written when the meeting ends either way.",
                    isOn: $showsLiveTranscript
                )
            }

            // Here as well as under Permissions: it is the one permission
            // that only meetings need, and without it half a call is missing.
            SettingsSection(title: "Permission") {
                PermissionSettingsRow(permission: .systemAudio)
            }
        }
    }
}

#Preview {
    MeetingsSettingsView()
        .environment(PermissionsModel())
        .padding()
        .frame(width: 620)
}
