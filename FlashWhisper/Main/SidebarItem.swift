//
//  SidebarItem.swift
//  FlashWhisper
//

import SwiftUI

/// A destination of the main window. Things that act instead of navigating,
/// such as opening Settings, are not destinations and are not listed here.
enum SidebarItem: String, CaseIterable, Identifiable {
    case home
    case meetings
    case vocabulary
    case help
    case whatsNew

    var id: Self { self }

    /// Main destinations, shown at the top of the sidebar.
    static let primary: [SidebarItem] = [.home, .meetings, .vocabulary]
    /// Utility destinations, pinned to the bottom of the sidebar.
    static let secondary: [SidebarItem] = [.help, .whatsNew]

    var isPrimary: Bool { Self.primary.contains(self) }

    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .meetings: "Meetings"
        case .vocabulary: "Vocabulary"
        case .help: "Help"
        case .whatsNew: "What's New"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house.fill"
        case .meetings: "doc.text.fill"
        case .vocabulary: "book.closed.fill"
        case .help: "questionmark.circle"
        case .whatsNew: "gift"
        }
    }

    /// Icon plate color for primary items.
    var tint: Color {
        switch self {
        case .home: .orange
        case .meetings: .purple
        default: .blue
        }
    }

    /// The digit that, with Command, opens a primary destination: ⌘1 for the
    /// first, in sidebar order.
    var shortcut: KeyEquivalent? {
        Self.primary.firstIndex(of: self).map { KeyEquivalent(Character(String($0 + 1))) }
    }
}
