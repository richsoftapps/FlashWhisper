//
//  SettingsPane.swift
//  FlashWhisper
//

import SwiftUI

enum SettingsPane: String, Identifiable {
    case models
    case dictation
    case meetings
    case appearance
    case sound
    case shortcuts
    case storage
    case application
    case permissions

    var id: Self { self }

    /// Sidebar sections, top to bottom.
    static let groups: [[SettingsPane]] = [
        [.models, .dictation, .meetings],
        [.appearance, .sound, .shortcuts],
        [.storage, .application, .permissions],
    ]

    var title: LocalizedStringKey {
        switch self {
        case .dictation: "Dictation"
        case .meetings: "Meetings"
        case .appearance: "Appearance"
        case .sound: "Sound"
        case .shortcuts: "Shortcuts"
        case .storage: "Storage"
        case .application: "Application"
        case .permissions: "Permissions"
        case .models: "Models"
        }
    }

    var symbolName: String {
        switch self {
        case .dictation: "waveform"
        case .meetings: "doc.text.fill"
        case .appearance: "circle.lefthalf.filled"
        case .sound: "speaker.wave.2.fill"
        case .shortcuts: "keyboard.fill"
        case .storage: "internaldrive.fill"
        case .application: "macwindow"
        case .permissions: "hand.raised.fill"
        case .models: "cpu"
        }
    }
}
