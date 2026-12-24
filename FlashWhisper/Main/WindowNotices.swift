//
//  WindowNotices.swift
//  FlashWhisper
//

import SwiftUI

/// What went wrong or needs a decision. On every page, because dictating,
/// recording and importing work from each of them.
struct WindowNotices: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(VoiceRecordingController.self) private var voiceRecording

    var body: some View {
        Group {
            DictationNotices { navigation.openSettings(.models) }
            FnKeyNotice()
            if let error = voiceRecording.errorMessage {
                Notice(text: "\(error)", symbolName: "xmark.octagon.fill", tint: .red, onDismiss: voiceRecording.dismissError)
            }
            if let error = navigation.importPickerError {
                Notice(text: "\(error)", symbolName: "xmark.octagon.fill", tint: .red, onDismiss: {
                    navigation.importPickerError = nil
                })
            }
        }
        .padding(.horizontal, 20)
        // Of each notice, so that without any there is no gap.
        .padding(.vertical, 5)
    }
}

/// The required permissions that are missing, in a bar across the top. Takes no room while there are none.
struct PermissionBar: View {
    @AppStorage(SettingsKey.startGoal) private var goal = StartGoal.dictation
    @Environment(PermissionsModel.self) private var permissions

    var body: some View {
        let missing = AppPermission.allCases.filter { permission in
            let needed = goal == .dictation || (goal == .meetings && permission == .microphone)
            return needed && !permission.isOptional && permissions.status(of: permission) != .granted
        }
        if !missing.isEmpty {
            VStack(spacing: 0) {
                ForEach(missing) { permission in
                    if permission != missing.first {
                        Divider().padding(.leading, 44)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        PermissionNotice(permission: permission)
                            .font(.callout)
                        Spacer(minLength: 12)
                        PermissionActionButton(permission: permission)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                }
                Divider()
            }
            .background(.primary.opacity(0.04))
        }
    }
}
