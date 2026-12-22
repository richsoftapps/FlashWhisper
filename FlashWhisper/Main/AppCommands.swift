//
//  AppCommands.swift
//  FlashWhisper
//

import SwiftUI

/// The app's menu bar commands. Everything the sidebar and Home's tiles can do is also here,
/// with a keyboard shortcut:
///
/// - FlashWhisper › Settings… (⌘,)
/// - File › Import Files… (⌘O), in place of New Window: there is one window
/// - File › Start or Stop Recording, whose shortcut is set in Settings
/// - View › Toggle Sidebar (⌃⌘S) and each main destination (⌘1 to ⌘3)
/// - Help › Help and What's New
/// - Debug › Show Onboarding Again (development builds only)
struct AppCommands: Commands {
    let navigation: AppNavigation
    let voiceRecording: VoiceRecordingController
    /// `false` during onboarding, when the main window is not showing yet.
    let isEnabled: Bool

    @Environment(\.openWindow) private var openWindow
    #if DEBUG
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    #endif

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                showMainWindow()
                navigation.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(!isEnabled)
        }

        CommandGroup(replacing: .newItem) {
            Button("Import Files…") {
                showMainWindow()
                navigation.importFiles()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(!isEnabled)
            Button(voiceRecording.isRecording ? "Stop Recording" : "Start Recording") {
                Task { await voiceRecording.toggle() }
            }
            .disabled(!isEnabled || voiceRecording.isBusy)
        }

        CommandGroup(before: .toolbar) {
            Button(navigation.sidebarToggleTitle) {
                showMainWindow()
                navigation.isSidebarVisible.toggle()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(!isEnabled)
            Divider()
            ForEach(SidebarItem.primary) { item in
                Button(item.title) { go(to: item) }
                    .keyboardShortcut(item.shortcut ?? "0", modifiers: .command)
                    .disabled(!isEnabled)
            }
            Divider()
        }

        CommandGroup(replacing: .help) {
            Button("FlashWhisper Help") { go(to: .help) }
                .disabled(!isEnabled)
            Button("What's New") { go(to: .whatsNew) }
                .disabled(!isEnabled)
        }

        #if DEBUG
        CommandMenu(Text(verbatim: "Debug")) {
            Button {
                showMainWindow()
                hasCompletedOnboarding = false
            } label: {
                Text(verbatim: "Show Onboarding Again")
            }
            .disabled(!isEnabled)
        }
        #endif
    }

    private func go(to item: SidebarItem) {
        showMainWindow()
        navigation.settingsPane = nil
        navigation.selection = item
    }

    /// The window can be closed while the app keeps running for dictation.
    private func showMainWindow() {
        openWindow(id: FlashWhisperApp.mainWindowID)
    }
}
