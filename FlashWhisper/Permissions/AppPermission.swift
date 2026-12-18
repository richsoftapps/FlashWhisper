//
//  AppPermission.swift
//  FlashWhisper
//

import SwiftUI

enum PermissionStatus {
    case notDetermined
    case denied
    case granted
}

enum AppPermission: CaseIterable, Identifiable {
    case microphone
    case accessibility
    case systemAudio

    var id: Self { self }

    /// Optional permissions do not block finishing onboarding.
    var isOptional: Bool { self == .systemAudio }

    var title: LocalizedStringKey {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .systemAudio: "System audio"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .microphone: "Record your voice while you dictate"
        case .accessibility: "Insert your dictation into apps"
        case .systemAudio: "Record audio from meeting apps"
        }
    }

    var symbolName: String {
        switch self {
        case .microphone: "mic.fill"
        case .accessibility: "accessibility"
        case .systemAudio: "speaker.wave.2.fill"
        }
    }

    var tint: Color {
        switch self {
        case .microphone: .blue
        case .accessibility: .purple
        case .systemAudio: .gray
        }
    }

    /// The Privacy & Security pane where the user can change this permission.
    var settingsURL: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .systemAudio: "Privacy_AudioCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}
