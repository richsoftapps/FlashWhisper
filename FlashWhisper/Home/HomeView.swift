//
//  HomeView.swift
//  FlashWhisper
//

import Combine
import SwiftData
import SwiftUI

/// The Home page: what there is to do, the running imports and everything
/// transcribed so far, newest first. A recording opens its detail screen in
/// place of the list.
///
/// The parts that change on their own, the running imports and the history,
/// are views of their own, so that progress reports several times a second
/// redraw only the rows they belong to.
struct HomeView: View {
    // Kept here so that they are the same after a detail screen closes.
    @State private var opened: OpenedRecording?
    @State private var search = ""
    @State private var selection = RecordingSelection()
    @State private var filter = RecordingFilter.all
    /// Whether the list has moved under the header.
    @State private var isScrolled = false
    @State private var selectedDay: Date?
    @State private var showsCalendar = false
    @State private var today = Calendar.current.startOfDay(for: .now)
    @AppStorage(SettingsKey.showsSilentRecordings) private var showsSilent = false
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        Group {
            if let opened {
                RecordingDetail(recording: opened) {
                    self.opened = nil
                }
                .environment(\.recordingSearchTerm, search)
            } else {
                list
            }
        }
        .onChange(of: navigation.requestedDictation, initial: true) { _, requested in
            guard let requested else { return }
            navigation.requestedDictation = nil
            search = ""
            opened = .dictation(requested)
        }
        // One without text can be cleaned up while it is open.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            if case .dictation(let dictation) = opened, dictation.isDeleted || dictation.modelContext == nil {
                opened = nil
            }
        }
        // The window can stay open past midnight.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Calendar.current.startOfDay(for: .now)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            // Stays in place, so search and the calendar are always in reach.
            if selection.isActive {
                SelectionHeader(selection: selection)
            } else {
                PageHeader(title: "Home") {
                    EmptyView()
                } actions: {
                    HomeActions { optionsMenu }
                    SearchField(prompt: "Search recordings", text: $search)
                }
            }

            Divider().opacity(isScrolled ? 1 : 0).zIndex(1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DictationBanner(
                        showsHint: !selection.isActive && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    HomeImportJobs { opened = $0 }
                    HomeHistory(
                        search: search, filter: $filter, selectedDay: $selectedDay, today: today,
                        selection: selection
                    ) { opened = $0 }
                }
                .padding(.horizontal, 28)
                .padding(.top, 20)
                .padding(.bottom, 28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 1 } action: { _, scrolled in
                isScrolled = scrolled
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            Picker("Show", selection: $filter) {
                ForEach(RecordingFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Button("Choose a Day…") { showsCalendar = true }
            Divider()
            Toggle("Show Recordings Without Speech", isOn: $showsSilent)
            Divider()
            Button("Select Recordings") { selection.begin() }
                .disabled(selection.entries.isEmpty)
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        // Lit while something is left out of the list.
        .buttonStyle(BarButtonStyle(isOn: filter != .all || selectedDay != nil))
        .barTip("Choose what to list")
        .popover(isPresented: $showsCalendar, arrowEdge: .bottom) {
            CalendarPopover(selectedDay: $selectedDay, today: today) { showsCalendar = false }
        }
    }
}

/// Imports that are waiting, running or failed. Shows nothing without any.
private struct HomeImportJobs: View {
    var onOpen: (OpenedRecording) -> Void

    @Environment(FileImportController.self) private var importer

    var body: some View {
        let jobs = importer.jobs
        if !jobs.isEmpty {
            VStack(spacing: 10) {
                ForEach(jobs) { job in
                    ImportJobRow(job: job) {
                        if let dictation = job.replacement as? Dictation {
                            onOpen(.dictation(dictation))
                        } else {
                            onOpen(.file(job.id))
                        }
                    } onPause: {
                        importer.pause(job.id)
                    } onRetry: {
                        importer.retry(job.id)
                    } onRemove: {
                        importer.remove(job.id)
                    }
                }
            }
        }
    }
}

#Preview {
    HomeView()
        .modelContainer(try! .inMemory())
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
        .environment(PermissionsModel())
        .frame(width: 720, height: 620)
}
