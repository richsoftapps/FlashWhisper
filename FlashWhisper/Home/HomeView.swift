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
    @State private var selectedDay: Date?
    @State private var today = Calendar.current.startOfDay(for: .now)
    @AppStorage(SettingsKey.showsSilentRecordings) private var showsSilent = false

    var body: some View {
        Group {
            if let opened {
                RecordingDetail(recording: opened) {
                    self.opened = nil
                }
            } else {
                list
            }
        }
        // The window can stay open past midnight.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Calendar.current.startOfDay(for: .now)
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Text("Home")
                        .font(.title2.weight(.semibold))
                    Spacer(minLength: 12)
                    SearchField(prompt: "Search recordings", text: $search)
                    CalendarButton(selectedDay: $selectedDay, today: today)
                    optionsMenu
                }

                HomeActions()

                HomeImportJobs { opened = .file($0) }
                HomeHistory(search: search, selectedDay: $selectedDay, today: today) { opened = $0 }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Show Recordings Without Speech", isOn: $showsSilent)
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("List options")
        .accessibilityLabel("List options")
    }
}

/// Imports that are waiting, running or failed. Shows nothing without any.
private struct HomeImportJobs: View {
    var onOpen: (UUID) -> Void

    @Environment(FileImportController.self) private var importer

    var body: some View {
        let jobs = importer.jobs
        if !jobs.isEmpty {
            VStack(spacing: 10) {
                ForEach(jobs) { job in
                    ImportJobRow(job: job) {
                        onOpen(job.id)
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
