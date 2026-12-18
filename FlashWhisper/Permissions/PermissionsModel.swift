//
//  PermissionsModel.swift
//  FlashWhisper
//

import AppKit
import ApplicationServices
import AVFoundation
import Observation

@Observable
final class PermissionsModel {
    private(set) var statuses: [AppPermission: PermissionStatus] = [:]

    init() {
        refresh()
    }

    func status(of permission: AppPermission) -> PermissionStatus {
        statuses[permission] ?? .notDetermined
    }

    /// True once every non-optional permission is granted.
    var requiredPermissionsGranted: Bool {
        AppPermission.allCases
            .filter { !$0.isOptional }
            .allSatisfy { status(of: $0) == .granted }
    }

    /// Re-reads every permission from the system. Cheap enough to poll, which is
    /// the only way to notice a change made in System Settings.
    func refresh() {
        for permission in AppPermission.allCases {
            let current = Self.currentStatus(of: permission)
            if statuses[permission] != current {
                statuses[permission] = current
            }
        }
    }

    func request(_ permission: AppPermission) async {
        switch permission {
        case .microphone:
            if status(of: .microphone) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                openSettings(for: .microphone)
            }

        case .accessibility:
            // Registers the app in the Accessibility list (and shows the system
            // alert the first time). The switch itself can only be flipped by
            // the user in System Settings.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            openSettings(for: .accessibility)

        case .systemAudio:
            if status(of: .systemAudio) == .notDetermined, SystemAudioPermission.isAvailable {
                _ = await SystemAudioPermission.request()
            } else {
                openSettings(for: .systemAudio)
            }
        }
        refresh()
    }

    private func openSettings(for permission: AppPermission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }

    private static func currentStatus(of permission: AppPermission) -> PermissionStatus {
        switch permission {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .notDetermined: .notDetermined
            default: .denied
            }
        case .accessibility:
            // The system does not tell "never asked" apart from "switched off".
            AXIsProcessTrusted() ? .granted : .notDetermined
        case .systemAudio:
            SystemAudioPermission.status
        }
    }
}
