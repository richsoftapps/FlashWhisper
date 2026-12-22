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
    private static let titleBarHeight: CGFloat = 28
    /// From the top of the window to the middle of its close button.
    private static let windowControlsMidY: CGFloat = 16

    @AppStorage(SettingsKey.theme) private var theme: AppTheme = .auto
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DictationController.self) private var dictation
    @Environment(AppNavigation.self) private var navigation
    @Environment(SpeechModelManager.self) private var speechModels
    @Environment(MeetingController.self) private var meetings
    @Environment(VoiceRecordingController.self) private var voiceRecording
    @Environment(PermissionsModel.self) private var permissions
    @Environment(FileImportController.self) private var importer

    @State private var isDropTargeted = false
    @State private var pickerError: String?

    var body: some View {
        @Bindable var navigation = navigation
        HStack(spacing: 0) {
            SidebarView(isMeetingRecording: meetings.isRecording)

            VStack(spacing: 0) {
                // Above every page, not only Home: dictation is broken
                // wherever the user happens to be.
                PermissionBar()
                notices
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, Self.titleBarHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.contentBackground)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: navigation.isSidebarVisible)
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: Self.titleBarHeight)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .overlay(alignment: .leading) {
                    SidebarToggle(isMeetingRecording: meetings.isRecording)
                        .padding(.leading, 80) // Clear the window controls.
                        // Their middle is a little under that of the title bar.
                        .offset(y: Self.windowControlsMidY - Self.titleBarHeight / 2)
                }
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
                        pickerError = error.localizedDescription
                    }
                }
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
            dictation.startMonitoring()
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.appDidBecomeActive()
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

    /// Queues the files and shows Home, where their progress is.
    private func importFiles(_ urls: [URL]) {
        pickerError = nil
        importer.enqueue(urls)
        navigation.selection = .home
    }

    /// Above every page, because dictating, recording and importing work from each of them.
    private var notices: some View {
        Group {
            DictationNotices { navigation.openSettings(.models) }
            FnKeyNotice()
            if let error = voiceRecording.errorMessage {
                Notice(text: "\(error)", symbolName: "xmark.octagon.fill", tint: .red)
            }
            if let pickerError {
                Notice(text: "\(pickerError)", symbolName: "xmark.octagon.fill", tint: .red)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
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

/// The required permissions that are missing, in a bar across the top. Takes no room while there are none.
private struct PermissionBar: View {
    @Environment(PermissionsModel.self) private var permissions

    var body: some View {
        let missing = AppPermission.allCases.filter { !$0.isOptional && permissions.status(of: $0) != .granted }
        if !missing.isEmpty {
            VStack(spacing: 0) {
                ForEach(missing) { permission in
                    if permission != missing.first {
                        Divider().padding(.leading, 44)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        PermissionNotice(permission: permission)
                            .font(.callout)
                        Spacer(minLength: 12)
                        PermissionActionButton(permission: permission)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                }
                Divider()
            }
            .background(.primary.opacity(0.04))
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
