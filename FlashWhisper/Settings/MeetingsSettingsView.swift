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
        VStack(spacing: 10) {
            DictationSettingsCard {
                DictationSettingsRow(
                    title: "When a Call Starts",
                    help: "FlashWhisper notices when Zoom, Teams, FaceTime, Slack or a browser starts using the microphone. It only sees that the app is listening, and nothing of the call."
                ) {
                    Picker("When a Call Starts", selection: $detection) {
                        ForEach(MeetingDetectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                Divider().padding(.leading, 16)

                DictationSettingsRow(
                    title: "Live Transcript",
                    help: "Shows what is being said while the meeting is recorded. The full transcript, with speakers, is written when the meeting ends either way."
                ) {
                    Toggle("Live Transcript", isOn: $showsLiveTranscript)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }

            SpeakerIdentificationSetting()

            // Here as well as under Permissions: it is the one permission
            // that only meetings need, and without it half a call is missing.
            DictationSettingsCard {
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
