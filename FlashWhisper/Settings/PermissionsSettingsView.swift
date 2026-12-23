//
//  PermissionsSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Permissions pane: what the system lets the app do, by what needs it,
/// and the way to get back anything that is missing.
struct PermissionsSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: settingsSectionSpacing) {
            SettingsSection(title: "Dictation") {
                PermissionSettingsRow(permission: .microphone)
                PermissionSettingsRow(permission: .accessibility)
            }

            SettingsSection(title: "Meetings") {
                PermissionSettingsRow(permission: .systemAudio)
                PermissionSettingsRow(permission: .calendar)
            }

            HStack(spacing: 4) {
                Text("You can change these at any time in System Settings.")
                    .foregroundStyle(.secondary)
                Button("Open Privacy & Security…") {
                    NSWorkspace.shared.open(Self.privacyURL)
                }
                .buttonStyle(.link)
            }
            .font(.caption)
            .padding(.leading, 4)
        }
    }

    private static let privacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!
}

#Preview {
    PermissionsSettingsView()
        .environment(PermissionsModel())
        .padding()
        .frame(width: 620)
}
