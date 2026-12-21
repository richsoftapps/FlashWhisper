//
//  MicrophoneAccess.swift
//  FlashWhisper
//

import AppKit
import AVFoundation

/// Says that the microphone is not available when a recording was asked for
/// from outside the main window: by a shortcut in another app, or from the
/// meeting prompt. There the notice in the window is not in sight, and
/// without this nothing at all would happen.
enum MicrophoneAccess {
    private static var isAsking = false

    static var isGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Asks for the microphone in the way that can still work: the system's
    /// question if it has not been asked yet, otherwise an alert that leads
    /// to System Settings. Returns at once; the user starts again afterwards.
    static func recover() {
        // Not from inside a shortcut's event tap, which must return quickly.
        Task { @MainActor in
            guard !isAsking, !isGranted else { return }
            isAsking = true
            defer { isAsking = false }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            case .restricted:
                show(
                    informativeText: String(localized: "Microphone access is restricted on this Mac, by a profile or by Screen Time."),
                    opensSettings: false
                )
            default:
                show(
                    informativeText: String(localized: "Turn on FlashWhisper in System Settings › Privacy & Security › Microphone, then try again."),
                    opensSettings: true
                )
            }
        }
    }

    private static func show(informativeText: String, opensSettings: Bool) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "FlashWhisper cannot use the microphone")
        alert.informativeText = informativeText
        if opensSettings {
            alert.addButton(withTitle: String(localized: "Open System Settings"))
            alert.addButton(withTitle: String(localized: "Cancel"))
        } else {
            alert.addButton(withTitle: String(localized: "OK"))
        }
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn, opensSettings {
            NSWorkspace.shared.open(AppPermission.microphone.settingsURL)
        }
    }
}
