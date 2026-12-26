//
//  DockVisibility.swift
//  FlashWhisper
//

import AppKit
import SwiftData
import SwiftUI

/// Whether the app has a Dock icon. Without one the menu bar icon is always
/// there: see `MenuBarContent`.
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
    /// Whether to go ahead with quitting. Set once there is something to lose.
    static var shouldQuit: () -> Bool = { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Self.shouldQuit() ? .terminateNow : .terminateCancel
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        DockVisibility.apply()
    }
}

/// The menu of the menu bar icon: the way back to the window once it is
/// closed, and what is wanted from within another app, which is to record, to
/// get at a recent dictation, and to change what the window's sidebar chooses.
struct MenuBarContent: View {
    let navigation: AppNavigation
    /// `false` during onboarding, when the main window is not showing yet.
    let isEnabled: Bool

    @Environment(\.openWindow) private var openWindow
    @Environment(SpeechModelManager.self) private var speechModels
    @Environment(DictationController.self) private var dictation
    @Environment(VoiceRecordingController.self) private var voiceRecording
    @Environment(MeetingController.self) private var meetings
    @AppStorage(SettingsKey.dictationLanguage) private var language = ""
    @AppStorage(SettingsKey.dictationStorage) private var storage = DictationStorage.audioAndText
    @Query(Self.recent) private var recentDictations: [Dictation]

    private static var recent: FetchDescriptor<Dictation> {
        var newest = FetchDescriptor<Dictation>(
            predicate: #Predicate { $0.text != "" }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        newest.fetchLimit = 5
        return newest
    }

    var body: some View {
        Button("Open FlashWhisper") { showMainWindow() }
        Button("Settings…") {
            showMainWindow()
            navigation.openSettings()
        }
        .disabled(!isEnabled)
        if isEnabled {
            Divider()
            Button(voiceRecording.isRecording ? "Stop Recording" : "Record Microphone") {
                Task { await voiceRecording.toggle() }
            }
            .disabled(voiceRecording.isBusy)
            Button(meetings.phase == .recording ? "End Meeting" : "Record Meeting") {
                Task {
                    if meetings.phase == .recording {
                        await meetings.stop()
                    } else {
                        await meetings.startFromPanel()
                    }
                }
            }
            .disabled(meetings.phase != .idle && meetings.phase != .recording)
            Divider()
            Button("Paste Last Dictation") { pasteLast() }
                .disabled(storage == .off || recentDictations.isEmpty || dictation.phase != .idle)
            // Only there when there is one: it is seldom needed.
            if dictation.lastCancelled != nil {
                Button("Insert Canceled Dictation") { insertCancelled() }
                    .disabled(dictation.phase != .idle)
            }
            Menu("Copy Recent Dictation") {
                ForEach(recentDictations) { recent in
                    Button { copy(recent.text) } label: {
                        Text(verbatim: Self.menuTitle(of: recent.text))
                    }
                }
            }
            .disabled(storage == .off || recentDictations.isEmpty)
            Divider()
            MicrophoneOptions()
            let installed = speechModels.installedModels
            if !installed.isEmpty {
                Picker("Model", selection: Bindable(speechModels).selectedModelID) {
                    ModelPickerOptions(models: installed)
                }
                Menu("Language") {
                    if let mismatch = LanguageMismatch(language: language, models: speechModels) {
                        LanguageMismatchOptions(mismatch: mismatch) {
                            showMainWindow()
                            navigation.openSettings(.models)
                        }
                    }
                    LanguageOptions(model: speechModels.selectedModel, selection: $language, showsMismatch: true)
                }
                .disabled(speechModels.selectedModel == nil)
            }
        }
        Divider()
        Button("Quit FlashWhisper") { NSApp.terminate(nil) }
    }

    private func pasteLast() {
        Task {
            // Once the menu is gone and the app in front has the keyboard again.
            try? await Task.sleep(for: .milliseconds(150))
            dictation.pasteLast()
        }
    }

    private func insertCancelled() {
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            dictation.undoCancel()
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The start of a text, on one line.
    private static func menuTitle(of text: String) -> String {
        let line = text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 50 ? line.prefix(50).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    private func showMainWindow() {
        openWindow(id: FlashWhisperApp.mainWindowID)
        // An app without a Dock icon does not come forward by itself.
        NSApp.activate()
    }
}
