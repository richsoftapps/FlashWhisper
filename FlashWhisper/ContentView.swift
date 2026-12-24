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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DictationController.self) private var dictation
    @Environment(AppNavigation.self) private var navigation
    @Environment(SpeechModelManager.self) private var speechModels
    @Environment(MeetingController.self) private var meetings
    @Environment(MeetingCalendar.self) private var calendar
    @Environment(VoiceRecordingController.self) private var voiceRecording
    @Environment(PermissionsModel.self) private var permissions
    @Environment(FileImportController.self) private var importer

    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var navigation = navigation
        HStack(spacing: 0) {
            SidebarView(isMeetingRecording: meetings.isRecording)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.contentBackground)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: navigation.isSidebarVisible)
        .background(WindowBarSetup())
        .overlay(alignment: .topLeading) {
            SidebarToggle(isMeetingRecording: meetings.isRecording)
                .frame(height: WindowBar.height)
                // At the end of the sidebar, in line with its rows, or next
                // to the window controls while it is hidden.
                .padding(
                    .leading,
                    navigation.isSidebarVisible ? SidebarView.width - SidebarToggle.size - 8 : WindowBar.toggleLeading
                )
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: navigation.isSidebarVisible)
                // Always available, separate from any page's own file picker.
                .fileImporter(
                    isPresented: $navigation.isImportPickerPresented,
                    allowedContentTypes: FileImportController.contentTypes,
                    allowsMultipleSelection: true
                ) { result in
                    switch result {
                    case .success(let urls):
                        importFiles(urls)
                    case .failure(let error as CocoaError) where error.code == .userCancelled:
                        break
                    case .failure(let error):
                        navigation.importPickerError = error.localizedDescription
                    }
                }
        }
        .showsBarTips()
        .alert("No speech found after retrying", isPresented: Binding {
            !importer.emptyMeetingWarnings.isEmpty
        } set: { visible in
            if !visible { importer.emptyMeetingWarnings.removeAll() }
        }) {
            Button("OK", role: .cancel) {}
        } message: {
            let names = importer.emptyMeetingWarnings.joined(separator: "\n")
            Text("The transcript is still empty after one retry. Your automatic audio deletion setting applies to these meetings.\n\n\(names)")
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let dropped = urls.filter(\.isFileURL)
            guard !dropped.isEmpty else { return false }
            importFiles(dropped)
            return true
        } isTargeted: {
            isDropTargeted = $0
        }
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 640)
        .sheet(item: $navigation.settingsPane) { pane in
            SettingsView(initialPane: pane)
        }
        .task {
            if permissions.status(of: .accessibility) == .granted { dictation.startMonitoring() }
            // Load the model now, so the first dictation does not wait for it.
            speechModels.preloadSelectedModel()
            // What a quit or a crash left unfinished is not lost.
            await meetings.recoverInterruptedRecordings { $0 == voiceRecording.folder }
        }
        .task {
            // A permission can be given or taken away at any time in System Settings.
            await permissions.watch()
        }
        .onChange(of: permissions.status(of: .accessibility)) { _, status in
            // The shortcuts start working the moment access is granted,
            // without waiting for the app to come to the front.
            if status == .granted {
                dictation.startMonitoring()
            } else {
                dictation.stopMonitoring()
            }
        }
        // Here, as it can start and end while another page is showing.
        .onChange(of: meetings.phase, initial: true) { _, phase in
            navigation.meetingPhaseChanged(to: phase, startedAutomatically: meetings.startedAutomatically)
        }
        .onChange(of: permissions.status(of: .calendar)) {
            Task { await calendar.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.appDidBecomeActive()
            // Events from other apps only start arriving once Accessibility
            // access is granted, which happens while the app is in the background.
            if dictation.phase == .idle, permissions.status(of: .accessibility) == .granted {
                dictation.startMonitoring()
            }
        }
        .onChange(of: theme, initial: true) {
            // Set on the app rather than with preferredColorScheme so sheets and
            // any other windows switch too.
            NSApp.appearance = theme.appearance
        }
    }

    /// Queues the files and shows Home, where their progress is.
    private func importFiles(_ urls: [URL]) {
        navigation.importPickerError = nil
        importer.enqueue(urls)
        navigation.showImports()
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.selection {
        case .home:
            HomeView()
        case .meetings:
            MeetingsView()
        case .vocabulary:
            VocabularyView()
        case .whatsNew:
            WhatsNewView()
        default:
            VStack(spacing: 0) {
                PageBar { Spacer() }
                placeholder
                    .frame(maxHeight: .infinity)
            }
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
        .environment(PermissionsModel())
}
