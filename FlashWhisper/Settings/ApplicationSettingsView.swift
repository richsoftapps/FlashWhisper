//
//  ApplicationSettingsView.swift
//  FlashWhisper
//

import ServiceManagement
import SwiftUI

/// The Application pane: how the app starts, where it shows, and the
/// folder it watches.
struct ApplicationSettingsView: View {
    @AppStorage(SettingsKey.errorLogging) private var logsErrors = false
    @AppStorage(SettingsKey.showInDock) private var showsInDock = SettingsDefault.showInDock
    @AppStorage(SettingsKey.showInMenuBar) private var showsInMenuBar = SettingsDefault.showInMenuBar

    /// Read from the system, which is where this is kept: it can also be
    /// changed in System Settings.
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?

    var body: some View {
        VStack(spacing: settingsSectionSpacing) {
            SettingsSection(title: "General") {
                SettingsToggle(
                    title: "Open at login",
                    help: "Opens FlashWhisper when you log in to your Mac, so dictation is ready without starting it yourself.",
                    error: loginItemError,
                    isOn: Binding { launchesAtLogin } set: { setLaunchesAtLogin($0) }
                )
                SettingsToggle(
                    title: "Show in Dock",
                    help: "Without a Dock icon, FlashWhisper stays in the menu bar. Open its window from the icon there.",
                    isOn: $showsInDock
                )
                SettingsToggle(
                    title: "Show in menu bar",
                    help: "Start a recording or copy a recent dictation from any app. The icon is always there while FlashWhisper is not in the Dock.",
                    isOn: Binding { showsInMenuBar || !showsInDock } set: { showsInMenuBar = $0 }
                )
                .disabled(!showsInDock)
            }

            WatchFolderSettings()

            SettingsSection(title: "Troubleshooting") {
                SettingsRow(
                    title: "Error logging",
                    help: "Writes what went wrong to a file on this Mac, to send along when you report an issue. It never holds what you said, and nothing is sent anywhere."
                ) {
                    if logsErrors {
                        Button("Show Log") { showLog() }
                            .controlSize(.small)
                    }
                    Toggle("Error logging", isOn: $logsErrors)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }
        }
        .onChange(of: showsInDock) { _, isShown in
            DockVisibility.apply(isShown: isShown)
        }
    }

    // MARK: Actions

    private func setLaunchesAtLogin(_ launches: Bool) {
        do {
            if launches {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemError = nil
        } catch {
            loginItemError = error.localizedDescription
            ErrorLog.record(error, in: "Launch on login")
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func showLog() {
        let url = ErrorLog.fileURL
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            // Nothing has gone wrong yet: show where the file will be.
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }
}
