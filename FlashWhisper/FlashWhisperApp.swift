//
//  FlashWhisperApp.swift
//  FlashWhisper
//
//  Created by Inyoung on 12/18/26.
//

import SwiftData
import SwiftUI

@main
struct FlashWhisperApp: App {
    private let modelContainer: ModelContainer
    @State private var speechModels: SpeechModelManager
    @State private var dictation: DictationController
    @State private var fileImporter: FileImportController
    @State private var navigation: AppNavigation
    @State private var permissions = PermissionsModel()
    @State private var speakers: SpeakerAnalysisController
    @State private var meetings: MeetingController
    @State private var calendar: MeetingCalendar
    @State private var voiceRecording: VoiceRecordingController
    @State private var meetingPanel: MeetingRecordingPanel
    @State private var recordingCleaner: RecordingCleaner
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @AppStorage(SettingsKey.showInDock) private var showsInDock = SettingsDefault.showInDock
    @AppStorage(SettingsKey.showInMenuBar) private var showsInMenuBar = SettingsDefault.showInMenuBar

    static let mainWindowID = "main"

    init() {
        do {
            let container = try ModelContainer.app()
            let navigation = AppNavigation()
            _navigation = State(initialValue: navigation)
            let models = SpeechModelManager.live()
            modelContainer = container
            _speechModels = State(initialValue: models)
            let speakers = SpeakerAnalysisController()
            _speakers = State(initialValue: speakers)
            let importer = FileImportController(speechModels: models, speakers: speakers, modelContainer: container)
            _fileImporter = State(initialValue: importer)
            let calendar = MeetingCalendar()
            _calendar = State(initialValue: calendar)
            let meetings = MeetingController(
                importer: importer, speechModels: models, calendar: calendar, modelContainer: container
            )
            _meetings = State(initialValue: meetings)
            meetings.onEnded = { navigation.meetingEnded($0) }
            let meetingPanel = MeetingRecordingPanel(meetings: meetings) {
                navigation.showLiveMeeting()
                Self.showMainWindow()
            }
            _meetingPanel = State(initialValue: meetingPanel)
            meetings.onPhaseChange = { [weak meetingPanel] in meetingPanel?.update() }
            importer.onFinished = { [weak meetings] finished in
                // The app shows it itself.
                guard !NSApp.isActive else { return }
                meetings?.announce(finished) {
                    navigation.open(finished)
                    Self.showMainWindow()
                }
            }
            let voiceRecording = VoiceRecordingController(importer: importer)
            _voiceRecording = State(initialValue: voiceRecording)
            voiceRecording.onStart = { [weak voiceRecording] in
                meetings.offerInsteadOfMicrophone { await voiceRecording?.stop() }
            }
            let cleaner = RecordingCleaner(modelContainer: container, importer: importer, speakers: speakers)
            cleaner.start()
            _recordingCleaner = State(initialValue: cleaner)
            let dictation = DictationController(
                speechModels: models, speakers: speakers, modelContainer: container,
                onToggleRecording: { Task { await voiceRecording.toggle() } },
                onChooseModel: {
                    navigation.openSettings(.models)
                    Self.showMainWindow()
                }
            )
            _dictation = State(initialValue: dictation)
            AppDelegate.shouldQuit = {
                let quit = QuitGuard(
                    dictation: dictation, voiceRecording: voiceRecording, meetings: meetings, importer: importer
                )
                guard QuitGuard.isLoggingOut || quit.confirm() else { return false }
                meetings.endForQuitting()
                voiceRecording.endForQuitting()
                return true
            }
        } catch {
            // Nothing in the app works without its store.
            fatalError("Could not open the data store: \(error)")
        }
    }

    /// Brings the main window forward from where there is no `openWindow`.
    private static func showMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == mainWindowID }), window.isVisible || window.isMiniaturized {
            window.makeKeyAndOrderFront(nil)
        } else {
            // As a click on the Dock icon does, which opens it again.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }

    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some Scene {
        // One window, not a group: a second one would only duplicate the first.
        Window("FlashWhisper", id: Self.mainWindowID) {
            if hasCompletedOnboarding {
                ContentView()
            } else {
                OnboardingView {
                    hasCompletedOnboarding = true
                }
                // Trying the shortcut there must not start a dictation. They
                // are only on already when onboarding is shown again.
                .onAppear { dictation.stopMonitoring() }
            }
        }
        .environment(speechModels)
        .environment(dictation)
        .environment(fileImporter)
        .environment(navigation)
        .environment(permissions)
        .environment(speakers)
        .environment(meetings)
        .environment(calendar)
        .environment(voiceRecording)
        .environment(recordingCleaner)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .modelContainer(modelContainer)
        .commands {
            AppCommands(
                navigation: navigation, voiceRecording: voiceRecording, meetings: meetings,
                isEnabled: hasCompletedOnboarding
            )
            #if DEBUG
            DebugCommands(
                navigation: navigation, permissions: permissions, hasCompletedOnboarding: $hasCompletedOnboarding
            ) {
                dictation.phase == .idle && voiceRecording.phase == .idle && meetings.phase == .idle
            }
            #endif
        }

        // Always there while there is no Dock icon, as the way back to the
        // window. Dragging it out of the menu bar then brings the Dock icon back.
        MenuBarExtra("FlashWhisper", systemImage: menuBarSymbol, isInserted: Binding {
            showsInMenuBar || !showsInDock
        } set: { isInserted in
            guard !isInserted else { return }
            showsInMenuBar = false
            showsInDock = true
            DockVisibility.apply(isShown: true)
        }) {
            MenuBarContent(navigation: navigation, isEnabled: hasCompletedOnboarding)
                .environment(speechModels)
                .environment(dictation)
                .environment(voiceRecording)
                .environment(meetings)
                .modelContainer(modelContainer)
        }
    }

    /// Filled while something is recorded, which may be out of sight.
    private var menuBarSymbol: String {
        let isRecording = dictation.phase == .recording || voiceRecording.isRecording || meetings.phase == .recording
        return isRecording ? "waveform.circle.fill" : "waveform"
    }
}
