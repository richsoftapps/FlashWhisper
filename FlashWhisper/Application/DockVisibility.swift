//
//  DockVisibility.swift
//  FlashWhisper
//

import AppKit
import SwiftUI

/// Whether the app has a Dock icon. Without one it lives in the menu bar:
/// see `MenuBarContent`.
enum DockVisibility {
    static var isShown: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.showInDock) as? Bool ?? SettingsDefault.showInDock
    }

    static func apply(isShown: Bool = isShown) {
        let policy: NSApplication.ActivationPolicy = isShown ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let hadWindows = NSApp.windows.contains { $0.isVisible && $0.canBecomeKey }
        NSApp.setActivationPolicy(policy)
        // Losing the Dock icon also puts the app behind the others, taking
        // the Settings sheet the switch is in with it.
        if hadWindows {
            DispatchQueue.main.async {
                NSApp.activate()
                NSApp.windows.first { $0.isVisible && $0.canBecomeKey }?.makeKeyAndOrderFront(nil)
            }
        }
    }
}

/// Applies the Dock setting before the icon has a chance to show.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        DockVisibility.apply()
    }
}

/// The menu of the menu bar icon, which is there while the Dock icon is not:
/// the way back to the window once it is closed, and what the sidebar of the
/// window chooses, for changing it from within another app.
struct MenuBarContent: View {
    let navigation: AppNavigation
    /// `false` during onboarding, when the main window is not showing yet.
    let isEnabled: Bool

    @Environment(\.openWindow) private var openWindow
    @Environment(SpeechModelManager.self) private var speechModels
    @AppStorage(SettingsKey.dictationLanguage) private var language = ""

    var body: some View {
        Button("Open FlashWhisper") { showMainWindow() }
        Button("Settings…") {
            showMainWindow()
            navigation.openSettings()
        }
        .disabled(!isEnabled)
        if isEnabled {
            Divider()
            MicrophoneOptions()
            let installed = speechModels.installedModels
            if !installed.isEmpty {
                Picker("Model", selection: Bindable(speechModels).selectedModelID) {
                    ModelPickerOptions(models: installed)
                }
                Menu("Language") {
                    LanguageOptions(model: speechModels.selectedModel, selection: $language)
                }
                .disabled(speechModels.selectedModel == nil)
            }
        }
        Divider()
        Button("Quit FlashWhisper") { NSApp.terminate(nil) }
    }

    private func showMainWindow() {
        openWindow(id: FlashWhisperApp.mainWindowID)
        // An app without a Dock icon does not come forward by itself.
        NSApp.activate()
    }
}
