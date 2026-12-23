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
    @State private var navigation = AppNavigation()
    @State private var permissions = PermissionsModel()
    @State private var speakers: SpeakerAnalysisController
    @State private var meetings: MeetingController
    @State private var calendar: MeetingCalendar
    @State private var voiceRecording: VoiceRecordingController
    @State private var recordingCleaner: RecordingCleaner
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @AppStorage(SettingsKey.showInDock) private var showsInDock = SettingsDefault.showInDock

    static let mainWindowID = "main"

    init() {
        do {
            let container = try ModelContainer.app()
            let models = SpeechModelManager.live()
            modelContainer = container
            _speechModels = State(initialValue: models)
            let speakers = SpeakerAnalysisController()
            _speakers = State(initialValue: speakers)
            let importer = FileImportController(speechModels: models, speakers: speakers, modelContainer: container)
            _fileImporter = State(initialValue: importer)
            let calendar = MeetingCalendar()
            _calendar = State(initialValue: calendar)
            _meetings = State(initialValue: MeetingController(
                importer: importer, speechModels: models, calendar: calendar, modelContainer: container
            ))
            let voiceRecording = VoiceRecordingController(importer: importer)
            _voiceRecording = State(initialValue: voiceRecording)
            let cleaner = RecordingCleaner(modelContainer: container, importer: importer, speakers: speakers)
            cleaner.start()
            _recordingCleaner = State(initialValue: cleaner)
            _dictation = State(initialValue: DictationController(
                speechModels: models, speakers: speakers, modelContainer: container,
                onToggleRecording: { Task { await voiceRecording.toggle() } }
            ))
        } catch {
            // Nothing in the app works without its store.
            fatalError("Could not open the data store: \(error)")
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
            AppCommands(navigation: navigation, voiceRecording: voiceRecording, isEnabled: hasCompletedOnboarding)
            #if DEBUG
            DebugCommands(
                navigation: navigation, permissions: permissions, hasCompletedOnboarding: $hasCompletedOnboarding
            ) {
                dictation.phase == .idle && voiceRecording.phase == .idle && meetings.phase == .idle
            }
            #endif
        }

        // The way back to the window while there is no Dock icon. Dragging
        // the icon out of the menu bar brings the Dock icon back.
        MenuBarExtra("FlashWhisper", systemImage: "waveform", isInserted: Binding { !showsInDock } set: {
            showsInDock = !$0
            DockVisibility.apply(isShown: !$0)
        }) {
            MenuBarContent(navigation: navigation, isEnabled: hasCompletedOnboarding)
                .environment(speechModels)
        }
    }
}
