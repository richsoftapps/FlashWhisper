//
//  PermissionViews.swift
//  FlashWhisper
//

import SwiftUI

/// The sentence for a missing permission: what does not work without it, or
/// how to get it back once System Settings has not helped. Empty while the
/// permission is granted.
struct PermissionNotice: View {
    let permission: AppPermission

    @Environment(PermissionsModel.self) private var model

    var body: some View {
        if model.stuck.contains(permission) {
            text(permission.stuckNotice)
        } else if let notice = permission.notice(for: model.status(of: permission)) {
            text(notice)
        }
    }

    private func text(_ key: LocalizedStringKey) -> some View {
        Text(key).fixedSize(horizontal: false, vertical: true)
    }
}

/// The button that gets a missing permission back: the system's question,
/// System Settings, or a reset, whichever can still work. Nothing while the
/// permission is granted or restricted.
struct PermissionActionButton: View {
    let permission: AppPermission

    @Environment(PermissionsModel.self) private var model

    var body: some View {
        if let action = model.action(for: permission) {
            Button(action.title(for: permission)) {
                Task { await model.perform(action, for: permission) }
            }
        }
    }
}

/// One permission in Settings: its name and what it is for, whether the
/// app has it, and the way to get it if not.
struct PermissionSettingsRow: View {
    let permission: AppPermission

    @Environment(PermissionsModel.self) private var model

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(permission.title)
                    .font(.callout.weight(.medium))
                Text(model.stuck.contains(permission) ? permission.stuckNotice : permission.help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Text(statusTitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            PermissionActionButton(permission: permission)
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var statusTitle: LocalizedStringKey {
        switch model.status(of: permission) {
        case .granted: "Allowed"
        case .restricted: "Restricted on this Mac"
        case .notDetermined: "Not asked yet"
        case .denied: "Off"
        }
    }
}

/// Under the meeting recorder for as long as system audio is not allowed:
/// a meeting can still be recorded, but only the user's own side of it. Said
/// before the recording starts, when something can still be done about it.
struct SystemAudioNote: View {
    @Environment(PermissionsModel.self) private var model

    var body: some View {
        let status = model.status(of: .systemAudio)
        if status != .granted {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: status == .notDetermined ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.callout)
                    .foregroundStyle(status == .notDetermined ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status == .notDetermined ? "Allow system audio to record the whole call" : "Only your side of a call is recorded")
                        .font(.callout.weight(.medium))
                    Text(detail(for: status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                PermissionActionButton(permission: .systemAudio)
                    .controlSize(.small)
                    .fixedSize()
            }
            .padding(12)
            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func detail(for status: PermissionStatus) -> LocalizedStringKey {
        if model.stuck.contains(.systemAudio) { return AppPermission.systemAudio.stuckNotice }
        return switch status {
        case .notDetermined:
            "The others in a call come through your Mac's sound, not your microphone. Without this they are missing from the recording and the transcript."
        case .restricted:
            "System audio recording is restricted on this Mac, by a profile or by Screen Time, so the others in a call are not recorded."
        default:
            "System audio recording is off, so the others in a call are missing from the transcript. Turn on FlashWhisper in System Settings › Privacy & Security › Screen & System Audio Recording, under System Audio Recording Only."
        }
    }
}
