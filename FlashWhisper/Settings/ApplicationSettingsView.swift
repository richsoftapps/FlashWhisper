//
//  ApplicationSettingsView.swift
//  FlashWhisper
//

import ServiceManagement
import SwiftUI

/// The Application pane: how the app starts, what it keeps on disk, and
/// where it shows.
struct ApplicationSettingsView: View {
    @Environment(RecordingCleaner.self) private var cleaner
    @AppStorage(SettingsKey.errorLogging) private var logsErrors = false
    @AppStorage(SettingsKey.recordingRetention) private var retention = RecordingRetention.forever
    @AppStorage(SettingsKey.showInDock) private var showsInDock = SettingsDefault.showInDock

    /// Read from the system, which is where this is kept: it can also be
    /// changed in System Settings.
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?
    /// A shorter period waiting for the user to agree to what it deletes now.
    @State private var pendingRetention: PendingRetention?

    private struct PendingRetention {
        let retention: RecordingRetention
        let expiredCount: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DictationSettingsCard {
                DictationSettingsRow(
                    title: "Launch on login",
                    help: "Opens FlashWhisper when you log in to your Mac, so dictation is ready without starting it yourself."
                ) {
                    Toggle("Launch on login", isOn: Binding { launchesAtLogin } set: { setLaunchesAtLogin($0) })
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                if let loginItemError {
                    Text(verbatim: loginItemError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                Divider().padding(.leading, 16)

                DictationSettingsRow(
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

                Divider().padding(.leading, 16)

                DictationSettingsRow(
                    title: "Keep recordings for",
                    help: "How long the audio of dictations and meetings stays on this Mac. Older audio is deleted; the text stays in your history. Files you imported are not touched."
                ) {
                    Picker("Keep recordings for", selection: Binding { retention } set: { choose($0) }) {
                        ForEach(RecordingRetention.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Text("Permissions")
                .font(.callout.weight(.semibold))
                .padding(.top, 12)
                .padding(.leading, 2)

            DictationSettingsCard {
                ForEach(AppPermission.allCases) { permission in
                    if permission != AppPermission.allCases.first {
                        Divider().padding(.leading, 16)
                    }
                    PermissionSettingsRow(permission: permission)
                }
            }

            Text("Behavior")
                .font(.callout.weight(.semibold))
                .padding(.top, 12)
                .padding(.leading, 2)

            DictationSettingsCard {
                DictationSettingsRow(
                    title: "Show in Dock",
                    help: "Without a Dock icon, FlashWhisper stays in the menu bar. Open its window from the icon there."
                ) {
                    Toggle("Show in Dock", isOn: $showsInDock)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }
        }
        .onChange(of: showsInDock) { _, isShown in
            DockVisibility.apply(isShown: isShown)
        }
        .confirmationDialog(
            pendingRetention.map { Text("Delete \($0.expiredCount) older recordings?") } ?? Text(verbatim: ""),
            isPresented: Binding { pendingRetention != nil } set: { if !$0 { pendingRetention = nil } },
            presenting: pendingRetention
        ) { pending in
            Button("Delete", role: .destructive) {
                retention = pending.retention
                cleaner.sweep(for: pending.retention)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Their audio is older than this and is deleted now. The text stays in your history. This cannot be undone.")
        }
    }

    // MARK: Actions

    /// Asks first if the new period deletes something at once: a slip in a
    /// menu should not cost recordings.
    private func choose(_ new: RecordingRetention) {
        let expiredCount = cleaner.expiredCount(for: new)
        if expiredCount > 0 {
            pendingRetention = PendingRetention(retention: new, expiredCount: expiredCount)
        } else {
            retention = new
        }
    }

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
