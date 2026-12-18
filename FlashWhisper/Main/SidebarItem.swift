//
//  SidebarItem.swift
//  FlashWhisper
//

import SwiftUI

enum SidebarItem: CaseIterable, Identifiable {
    case home
    case dictate
    case meetings
    case vocabulary
    case help
    case settings
    case whatsNew

    var id: Self { self }

    /// Main destinations, shown at the top of the sidebar.
    static let primary: [SidebarItem] = [.home, .dictate, .meetings, .vocabulary]
    /// Utility destinations, pinned to the bottom of the sidebar.
    static let secondary: [SidebarItem] = [.help, .settings, .whatsNew]

    var isPrimary: Bool { Self.primary.contains(self) }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .dictate: "Dictate"
        case .meetings: "Meetings"
        case .vocabulary: "Vocabulary"
        case .help: "Help"
        case .settings: "Settings"
        case .whatsNew: "What's new"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house.fill"
        case .dictate: "quote.bubble.fill"
        case .meetings: "doc.text.fill"
        case .vocabulary: "book.closed.fill"
        case .help: "questionmark"
        case .settings: "gearshape"
        case .whatsNew: "gift.fill"
        }
    }

    /// Icon plate color for primary items.
    var tint: Color {
        self == .home ? .orange : .blue
    }
}
