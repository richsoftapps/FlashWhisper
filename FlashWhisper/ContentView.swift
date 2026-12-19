//
//  ContentView.swift
//  FlashWhisper
//
//  Created by Inyoung on 12/18/26.
//

import SwiftData
import SwiftUI

/// Main window: sidebar menu on the left, the selected destination on the right.
struct ContentView: View {
    @AppStorage(SettingsKey.theme) private var theme: AppTheme = .auto
    @Environment(DictationController.self) private var dictation
    @Environment(AppNavigation.self) private var navigation
    @Environment(SpeechModelManager.self) private var speechModels
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        @Bindable var navigation = navigation
        HStack(spacing: 0) {
            SidebarView()

            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(width: 1)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.contentBackground)
        }
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 640)
        .sheet(item: $navigation.settingsPane) { pane in
            SettingsView(initialPane: pane)
        }
        .task {
            dictation.startMonitoring()
            // Load the model now, so the first dictation does not wait for it.
            speechModels.preloadSelectedModel()
            // What a quit or a crash left unfinished is not lost.
            await meetings.recoverInterruptedRecordings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Events from other apps only start arriving once Accessibility
            // access is granted, which happens while the app is in the background.
            if dictation.phase == .idle {
                dictation.startMonitoring()
            }
        }
        .onChange(of: theme, initial: true) {
            // Set on the app rather than with preferredColorScheme so sheets and
            // any other windows switch too.
            NSApp.appearance = theme.appearance
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.selection {
        case .home:
            HomeView { navigation.openSettings(.models) }
        case .meetings:
            MeetingsView()
        case .vocabulary:
            VocabularyView()
        case .whatsNew:
            WhatsNewView()
        default:
            placeholder
        }
    }

    /// Placeholder until each destination gets its own screen.
    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: navigation.selection.symbolName)
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text(navigation.selection.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.85))
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(try! .inMemory())
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
}
