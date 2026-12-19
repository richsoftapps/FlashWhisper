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
    @State private var speakers: SpeakerAnalysisController

    static let mainWindowID = "main"

    init() {
        do {
            let container = try ModelContainer.app()
            let models = SpeechModelManager.live()
            modelContainer = container
            _speechModels = State(initialValue: models)
            let speakers = SpeakerAnalysisController()
            _speakers = State(initialValue: speakers)
            _fileImporter = State(initialValue: FileImportController(
                speechModels: models, speakers: speakers, modelContainer: container
            ))
            _dictation = State(initialValue: DictationController(
                speechModels: models, speakers: speakers, modelContainer: container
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
            }
        }
        .environment(speechModels)
        .environment(dictation)
        .environment(fileImporter)
        .environment(navigation)
        .environment(speakers)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .modelContainer(modelContainer)
        .commands {
            AppCommands(navigation: navigation, isEnabled: hasCompletedOnboarding)
        }
    }
}
