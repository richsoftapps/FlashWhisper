//
//  AppPermission.swift
//  FlashWhisper
//

import SwiftUI

enum PermissionStatus {
    case notDetermined
    case denied
    /// Switched off by a profile or by Screen Time: the user cannot change it.
    case restricted
    case granted
}

enum AppPermission: CaseIterable, Identifiable {
    case microphone
    case accessibility
    case systemAudio
    case calendar

    var id: Self { self }

    /// Optional permissions do not block finishing onboarding.
    var isOptional: Bool { self == .systemAudio || self == .calendar }

    /// Those asked for when the app is set up. The calendar is offered on the
    /// Meetings page, where it shows what it is good for.
    static let onboarding: [AppPermission] = [.microphone, .accessibility, .systemAudio]

    var title: LocalizedStringKey {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .systemAudio: "System audio"
        case .calendar: "Calendar"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .microphone: "Record your voice while you dictate"
        case .accessibility: "Insert your dictation into apps"
        case .systemAudio: "Record audio from meeting apps"
        case .calendar: "See and join your next meetings"
        }
    }

    var symbolName: String {
        switch self {
        case .microphone: "mic"
        case .accessibility: "accessibility"
        case .systemAudio: "speaker.wave.2"
        case .calendar: "calendar"
        }
    }

    /// What the permission is for and what happens without it, under its
    /// name in Settings.
    var help: LocalizedStringKey {
        switch self {
        case .microphone:
            "FlashWhisper listens only while you dictate or record a meeting."
        case .accessibility:
            "Lets the shortcuts work while another app is in front, and types the text where your cursor is. Without it the text is copied for you to paste."
        case .systemAudio:
            "Records what the others say in a call, which comes through your Mac's sound. Without it a meeting has only your side."
        case .calendar:
            "Shows your next meetings, joins them, and names recordings after them. Your calendar is only read, and stays on this Mac."
        }
    }

    /// What does not work while this permission is missing. `nil` when there
    /// is nothing to say: it is granted, or it is asked for when first needed.
    func notice(for status: PermissionStatus) -> LocalizedStringKey? {
        switch (self, status) {
        case (_, .granted), (.systemAudio, .notDetermined), (.calendar, _):
            nil
        case (.microphone, .notDetermined):
            "Dictation needs the microphone."
        case (.microphone, .denied):
            "Microphone access is off, so FlashWhisper cannot hear you."
        case (.microphone, .restricted):
            "Microphone access is restricted on this Mac."
        case (.accessibility, _):
            "Accessibility access is off. Shortcuts do not work in other apps, and text is copied instead of typed."
        case (.systemAudio, .restricted):
            "System audio recording is restricted on this Mac, so only your microphone is recorded."
        case (.systemAudio, .denied):
            "System audio recording is off, so only your microphone is recorded."
        }
    }

    /// Said in place of `notice` when switching the permission on in System
    /// Settings did not help. See `PermissionsModel.stuck`.
    var stuckNotice: LocalizedStringKey {
        switch self {
        case .microphone:
            "The microphone still looks off. If FlashWhisper is already on in System Settings, reset its access and allow it again."
        case .accessibility:
            "Accessibility still looks off. If FlashWhisper is already on in System Settings, reset its access and switch it on again."
        case .systemAudio:
            "System audio still looks off. If FlashWhisper is already on in System Settings, reset its access and allow it again."
        case .calendar:
            "The calendar still looks off. FlashWhisper needs Full Access in System Settings. If it already has it, reset its access and allow it again."
        }
    }

    /// The system's name for the permission, as `tccutil` takes it.
    var serviceName: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .systemAudio: "AudioCapture"
        case .calendar: "Calendar"
        }
    }

    /// The Privacy & Security pane where the user can change this permission.
    var settingsURL: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .systemAudio: "Privacy_ScreenCapture"
        case .calendar: "Privacy_Calendars"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

/// What can be done about a permission that is missing.
enum PermissionAction {
    /// The system's own question, which it asks only once.
    case ask
    case openSettings
    /// Forget what the system has on record for the app and start over.
    case reset

    func title(for permission: AppPermission) -> LocalizedStringKey {
        switch self {
        // Accessibility has no question to answer in place: the switch is
        // in System Settings from the start.
        case .ask: permission == .accessibility ? "Open Settings" : "Allow"
        case .openSettings: "Open Settings"
        case .reset: "Reset Access"
        }
    }
}
