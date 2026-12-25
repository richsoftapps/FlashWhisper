//
//  AppCommands.swift
//  FlashWhisper
//

import SwiftUI

/// The app's menu bar commands. Everything the sidebar and Home's tiles can do is also here,
/// with a keyboard shortcut:
///
/// - FlashWhisper › Settings… (⌘,)
/// - File › Transcribe Files… (⌘O), in place of New Window: there is one window
/// - File › Record Microphone, whose shortcut is set in Settings
/// - File › Record or End Meeting (⌘R)
/// - View › Toggle Sidebar (⌃⌘S) and each main destination (⌘1 to ⌘3)
/// - Help › Help and What's New
struct AppCommands: Commands {
    let navigation: AppNavigation
    let voiceRecording: VoiceRecordingController
    let meetings: MeetingController
    /// `false` during onboarding, when the main window is not showing yet.
    let isEnabled: Bool

    @Environment(\.openWindow) private var openWindow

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
            Button("Transcribe Files…") {
                showMainWindow()
                navigation.importFiles()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(!isEnabled)
            Button(voiceRecording.isRecording ? "Stop Recording" : "Record Microphone") {
                Task { await voiceRecording.toggle() }
            }
            .disabled(!isEnabled || voiceRecording.isBusy)
            Button(meetings.isRecording ? "End Meeting" : "Record Meeting", action: toggleMeeting)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!isEnabled || meetings.phase != .idle && !meetings.isRecording)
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
    }

    private func toggleMeeting() {
        if meetings.isRecording {
            Task {
                if let id = await meetings.stop() { navigation.meetings.openID = id }
            }
        } else {
            go(to: .meetings)
            Task { await meetings.start() }
        }
    }

    private func go(to item: SidebarItem) {
        showMainWindow()
        navigation.settingsPane = nil
        navigation.show(item)
    }

    /// The window can be closed while the app keeps running for dictation.
    private func showMainWindow() {
        openWindow(id: FlashWhisperApp.mainWindowID)
    }
}

#if DEBUG
struct DebugCommands: Commands {
    let navigation: AppNavigation
    let permissions: PermissionsModel
    @Binding var hasCompletedOnboarding: Bool
    let isIdle: () -> Bool

    @Environment(\.openWindow) private var openWindow

    private var canReset: Bool { isIdle() && !permissions.isResettingForTesting }

    var body: some Commands {
        CommandMenu(Text(verbatim: "Debug")) {
            Button {
                openWindow(id: FlashWhisperApp.mainWindowID)
                hasCompletedOnboarding = false
            } label: {
                Text(verbatim: "Show Onboarding Again")
            }
            .disabled(!hasCompletedOnboarding || !canReset)

            Menu("Reset Permissions") {
                ForEach(AppPermission.allCases) { permission in
                    Button { confirmReset([permission]) } label: {
                        Text(verbatim: "\(permission.debugTitle)…")
                    }
                }
                Divider()
                Button { confirmReset(AppPermission.allCases) } label: {
                    Text(verbatim: "All…")
                }
            }
            .disabled(!canReset)
        }
    }

    private func confirmReset(_ selected: [AppPermission]) {
        guard canReset else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Reset \(selected.map(\.debugTitle).formatted(.list(type: .and))) access?"
        alert.informativeText = """
            macOS will forget your choices for FlashWhisper, including other builds with the same bundle ID. \
            You can request access again on the Permissions screen.
            """
        alert.addButton(withTitle: "Reset").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, canReset else { return }

        openWindow(id: FlashWhisperApp.mainWindowID)
        Task {
            guard canReset else { return }
            let failures = await permissions.resetForTesting(selected)
            if hasCompletedOnboarding { navigation.openSettings(.permissions) }
            if !failures.isEmpty {
                let error = NSAlert()
                error.alertStyle = .warning
                error.messageText = "Couldn’t reset \(failures.map(\.debugTitle).formatted(.list(type: .and))) access"
                error.informativeText = "Check these permissions in System Settings, then try again."
                error.runModal()
            }
        }
    }
}

private extension AppPermission {
    var debugTitle: String { self == .systemAudio ? "System Audio" : serviceName }
}
#endif
