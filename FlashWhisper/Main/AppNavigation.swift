//
//  AppNavigation.swift
//  FlashWhisper
//

import Foundation
import Observation

/// Where the main window is. The sidebar, the menu bar commands and the
/// screens themselves all navigate through this one object, so they cannot
/// disagree about what is showing.
@Observable
final class AppNavigation {
    /// The destination showing in the main window. Remembered between launches.
    var selection: SidebarItem {
        didSet { UserDefaults.standard.set(selection.rawValue, forKey: SettingsKey.lastDestination) }
    }

    /// The settings pane showing in the sheet, or `nil` while it is closed.
    var settingsPane: SettingsPane?
    /// Whether Home's file picker is open.
    var isImportPickerPresented = false

    init() {
        selection = UserDefaults.standard.string(forKey: SettingsKey.lastDestination)
            .flatMap(SidebarItem.init(rawValue:)) ?? .home
    }

    func openSettings(_ pane: SettingsPane = .appearance) {
        settingsPane = pane
    }

    /// Goes to Home and opens its file picker.
    func importFiles() {
        settingsPane = nil
        selection = .home
        isImportPickerPresented = true
    }
}
