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
    @State private var speechModels = SpeechModelManager.live()

    init() {
        do {
            modelContainer = try .app()
        } catch {
            // Nothing in the app works without its store.
            fatalError("Could not open the data store: \(error)")
        }
    }

    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some Scene {
        WindowGroup {
            if hasCompletedOnboarding {
                ContentView()
            } else {
                OnboardingView {
                    hasCompletedOnboarding = true
                }
            }
        }
        .environment(speechModels)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .modelContainer(modelContainer)
    }
}
