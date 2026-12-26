//
//  MeetingsSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Meetings pane: what happens when a call starts, and whether a meeting
/// is transcribed while it runs.
struct MeetingsSettingsView: View {
    @AppStorage(SettingsKey.meetingDetection) private var detection = MeetingDetectionMode.ask
    @AppStorage(SettingsKey.meetingReminders) private var showsReminders = SettingsDefault.meetingReminders
    @AppStorage(SettingsKey.meetingIgnoredApps) private var ignoredApps = ""
    @Environment(PermissionsModel.self) private var permissions
    @AppStorage(SettingsKey.meetingControls) private var showsControls = SettingsDefault.meetingControls
    @AppStorage(SettingsKey.meetingLiveTranscript) private var showsLiveTranscript = SettingsDefault.meetingLiveTranscript

    var body: some View {
        VStack(spacing: settingsSectionSpacing) {
            SettingsSection(title: "Notifications") {
                SettingsRow(
                    title: "When a call starts",
                    detail: detection.detail,
                    help: "FlashWhisper notices when Zoom, Teams, FaceTime, Slack or a browser starts using the microphone. It only sees that the app is listening, and nothing of the call."
                ) {
                    Picker("When a call starts", selection: $detection) {
                        ForEach(MeetingDetectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if permissions.status(of: .calendar) == .granted {
                    SettingsToggle(
                        title: "Remind me when a meeting starts",
                        help: "Offers to join and record a meeting in your calendar, one minute before it starts.",
                        isOn: $showsReminders
                    )
                }
            }

            SettingsSection(title: "Calendar") {
                calendarRow
            }

            if detection != .off {
                SettingsSection(title: "Notice calls in") {
                    ForEach(Self.installedApps, id: \.self) { app in
                        appRow(app)
                    }
                }
            }

            SettingsSection(title: "Recording") {
                SettingsToggle(
                    title: "Live transcript",
                    help: "Shows what is being said while the meeting is recorded. The full transcript, with speakers, is written when the meeting ends either way.",
                    isOn: $showsLiveTranscript
                )
                SettingsToggle(
                    title: "Controls over other apps",
                    help: "Shows a small window with the time, a note, Pause and End while you are in another app. Others can see it if you share your whole screen.",
                    isOn: $showsControls
                )
                // Here as well as under Permissions: only meetings need it,
                // and without it half a call is missing.
                PermissionSettingsRow(permission: .systemAudio)
            }
        }
    }

    private var calendarRow: some View {
        let isStuck = permissions.stuck.contains(.calendar)
        return SettingsRow(
            title: "Apple Calendar",
            detail: isStuck ? AppPermission.calendar.stuckNotice : nil,
            help: "Shows your next meetings and names recordings after them. Your calendar is only read, and stays on this Mac. To see meetings of Teams, Outlook or Google, add the account in System Settings › Internet Accounts."
        ) {
            if permissions.status(of: .calendar) == .granted {
                Text("Connected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                PermissionActionButton(permission: .calendar)
                    .controlSize(.small)
            }
        }
    }

    private static var installedApps: [String] {
        MeetingCallDetector.appNames.filter { AppIcons.icon(forCallApp: $0) != nil }
    }

    private func appRow(_ app: String) -> some View {
        HStack(spacing: 10) {
            if let icon = AppIcons.icon(forCallApp: app) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
            }
            Text(verbatim: app)
                .font(.callout.weight(.medium))
            Spacer(minLength: 12)
            Toggle(app, isOn: isNoticed(app))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .settingsRowPadding()
    }

    private func isNoticed(_ app: String) -> Binding<Bool> {
        Binding {
            !ignoredApps.split(separator: "\n").contains(Substring(app))
        } set: { isOn in
            var names = ignoredApps.split(separator: "\n").map(String.init).filter { $0 != app }
            if !isOn { names.append(app) }
            ignoredApps = names.joined(separator: "\n")
        }
    }
}

#Preview {
    MeetingsSettingsView()
        .environment(PermissionsModel())
        .padding()
        .frame(width: 620)
}
