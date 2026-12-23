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

    var isSidebarVisible: Bool {
        didSet { UserDefaults.standard.set(isSidebarVisible, forKey: SettingsKey.isSidebarVisible) }
    }

    var sidebarToggleTitle: String {
        isSidebarVisible ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar")
    }

    /// The settings pane showing in the sheet, or `nil` while it is closed.
    var settingsPane: SettingsPane?
    /// Whether the file picker for imports is open.
    var isImportPickerPresented = false
    /// A dictation to show on Home, until Home has opened it.
    var requestedDictation: Dictation?
    /// Why the files picked last could not be opened.
    var importPickerError: String?

    init() {
        selection = UserDefaults.standard.string(forKey: SettingsKey.lastDestination)
            .flatMap(SidebarItem.init(rawValue:)) ?? .home
        isSidebarVisible = UserDefaults.standard.object(forKey: SettingsKey.isSidebarVisible) as? Bool ?? true
    }

    /// Shows a dictation, whichever page the window is on.
    func open(_ dictation: Dictation) {
        settingsPane = nil
        requestedDictation = dictation
        selection = .home
    }

    /// Opens Settings at `pane`, or where the user last was.
    func openSettings(_ pane: SettingsPane? = nil) {
        settingsPane = pane ?? UserDefaults.standard.string(forKey: SettingsKey.lastSettingsPane)
            .flatMap(SettingsPane.init(rawValue:)) ?? .models
    }

    /// Opens the file picker, over whichever page is showing.
    func importFiles() {
        settingsPane = nil
        isImportPickerPresented = true
    }
}
