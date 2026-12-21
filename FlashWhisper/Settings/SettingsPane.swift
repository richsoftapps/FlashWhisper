//
//  SettingsPane.swift
//  FlashWhisper
//

import SwiftUI

enum SettingsPane: Identifiable {
    case dictation
    case meetings
    case appearance
    case sound
    case shortcuts
    case application
    case permissions
    case models

    var id: Self { self }

    /// Sidebar sections, top to bottom.
    static let groups: [[SettingsPane]] = [
        [.dictation, .meetings],
        [.appearance, .sound, .shortcuts],
        [.application, .permissions, .models],
    ]

    var title: LocalizedStringKey {
        switch self {
        case .dictation: "Dictation"
        case .meetings: "Meetings"
        case .appearance: "Appearance"
        case .sound: "Sound"
        case .shortcuts: "Shortcuts"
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
        case .application: "macwindow"
        case .permissions: "hand.raised.fill"
        case .models: "cpu"
        }
    }
}
