//
//  AppSettings.swift
//  FlashWhisper
//

import AppKit
import SwiftUI

/// `UserDefaults` keys for user-facing settings.
enum SettingsKey {
    static let theme = "appTheme"
    static let recordingWindowStyle = "recordingWindowStyle"
    static let selectedSpeechModel = "selectedSpeechModel"
    static let lastDestination = "lastDestination"
    static let importTranscriptLayout = "importTranscriptLayout"
    static let identifySpeakersOnImport = "identifySpeakersOnImport"
    /// Language last chosen for transcribing a file again; empty for auto-detect.
    static let retranscribeLanguage = "retranscribeLanguage"
}

enum AppTheme: String, CaseIterable, Identifiable {
    case auto
    case light
    case dark

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// `nil` follows the system appearance.
    var appearance: NSAppearance? {
        switch self {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// How the floating window shown while recording looks.
enum RecordingWindowStyle: String, CaseIterable, Identifiable {
    case classic
    case mini
    case none

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .classic: "Classic"
        case .mini: "Mini"
        case .none: "None"
        }
    }
}

extension Color {
    /// A color that follows the window's light or dark appearance.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static let sidebarBackground = Color(light: NSColor(white: 0.93, alpha: 1), dark: NSColor(white: 0.12, alpha: 1))
    static let contentBackground = Color(light: NSColor(white: 0.98, alpha: 1), dark: NSColor(white: 0.15, alpha: 1))
}
