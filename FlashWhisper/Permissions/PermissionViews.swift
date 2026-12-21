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

/// One permission in Settings: its name, whether the app has it, and the
/// way to get it if not.
struct PermissionSettingsRow: View {
    let permission: AppPermission

    @Environment(PermissionsModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DictationSettingsRow(title: permission.title, help: permission.help) {
                Text(statusTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                PermissionActionButton(permission: permission)
                    .controlSize(.small)
            }
            if model.stuck.contains(permission) {
                Text(permission.stuckNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
        }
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

/// Under the meeting recorder while system audio is off: a meeting can
/// still be recorded, but with one side of it missing.
struct SystemAudioNote: View {
    @Environment(PermissionsModel.self) private var model

    var body: some View {
        if model.status(of: .systemAudio) != .granted, model.status(of: .systemAudio) != .notDetermined {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                PermissionNotice(permission: .systemAudio)
                    .foregroundStyle(.secondary)
                PermissionActionButton(permission: .systemAudio)
                    .buttonStyle(.link)
            }
            .font(.callout)
        }
    }
}
