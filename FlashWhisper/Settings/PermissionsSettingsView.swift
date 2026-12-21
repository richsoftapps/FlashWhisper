//
//  PermissionsSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Permissions pane: what the system lets the app do, by what needs it,
/// and the way to get back anything that is missing.
struct PermissionsSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dictation")
                .font(.callout.weight(.semibold))
                .padding(.leading, 2)

            DictationSettingsCard {
                PermissionSettingsRow(permission: .microphone)
                Divider().padding(.leading, 16)
                PermissionSettingsRow(permission: .accessibility)
            }

            Text("Meetings")
                .font(.callout.weight(.semibold))
                .padding(.top, 12)
                .padding(.leading, 2)

            DictationSettingsCard {
                PermissionSettingsRow(permission: .systemAudio)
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
            .padding(.top, 6)
            .padding(.leading, 2)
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
