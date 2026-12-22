//
//  HomeHistory.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// Dictations and imported files together, newest first, a day at a time:
/// all of them, those of one day, or those a search finds.
struct HomeHistory: View {
    let search: String
    @Binding var filter: RecordingFilter
    /// The start of the only day to list, or `nil` for every day.
    @Binding var selectedDay: Date?
    let today: Date
    let selection: RecordingSelection
    var onOpen: (OpenedRecording) -> Void

    @AppStorage(SettingsKey.showsSilentRecordings) private var showsSilent = false
    /// All rows share one player. Scrolling a row away doesn't stop the audio.
    @State private var player = ImportedAudioPlayer()
    @Query private var dictations: [Dictation]
    @Query private var files: [ImportedFile]

    var body: some View {
        let term = search.trimmingCharacters(in: .whitespaces)
        let found = RecordingEntry.newestFirst(dictations, files).filter { entry in
            (selectedDay == nil || Calendar.current.startOfDay(for: entry.date) == selectedDay)
                && (term.isEmpty || entry.matches(term))
        }
        let listed = showsSilent ? found : found.filter(\.hasSpeech)
        let shown = listed.filter(filter.includes)
        let hiddenCount = found.count(where: filter.includes) - shown.count

        VStack(alignment: .leading, spacing: 14) {
            // What narrows the list, and the way back.
            if selectedDay != nil || filter != .all {
                HStack(spacing: 8) {
                    if let selectedDay {
                        chip(
                            Text(selectedDay, format: .dateTime.weekday(.wide).month().day()),
                            symbolName: "calendar", help: "Show all days"
                        ) { self.selectedDay = nil }
                    }
                    if filter != .all {
                        chip(
                            Text(filter.title), symbolName: "line.3.horizontal.decrease", help: "Show all kinds"
                        ) { filter = .all }
                    }
                }
            }

            if shown.isEmpty {
                empty(for: term)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
            } else {
                // The day stays at the top while its recordings scroll by.
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(Self.days(of: shown), id: \.day) { day in
                        HomeDaySection(
                            title: HomeDayTitle.text(for: day.day, today: today),
                            entries: day.entries,
                            onOpen: onOpen
                        )
                    }
                }
                .environment(\.recordingSearchTerm, term)
            }

            if hiddenCount > 0 {
                HStack(spacing: 6) {
                    Text(hiddenCount == 1
                        ? "1 recording without speech is hidden."
                        : "\(hiddenCount) recordings without speech are hidden.")
                        .foregroundStyle(.secondary)
                    Button("Show") { showsSilent = true }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .help("Dictations without speech are deleted after \(RecordingCleaner.daysWithoutText) days.")
                .frame(maxWidth: .infinity)
            }
        }
        .selectable(shown, with: selection)
        .environment(player)
        // The list that comes may not have the row that is playing.
        .onChange(of: selectedDay) { player.unload() }
        .onChange(of: search) { player.unload() }
        .onChange(of: filter) { player.unload() }
        .onDisappear { player.unload() }
    }

    private func chip(
        _ title: Text, symbolName: String, help: LocalizedStringKey, onRemove: @escaping () -> Void
    ) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 6) {
                Image(systemName: symbolName)
                title
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private static func days(of entries: [RecordingEntry]) -> [(day: Date, entries: [RecordingEntry])] {
        var days: [(day: Date, entries: [RecordingEntry])] = []
        // Newest first, so each day's entries are adjacent.
        for entry in entries {
            let day = Calendar.current.startOfDay(for: entry.date)
            if days.last?.day != day { days.append((day, [])) }
            days[days.count - 1].entries.append(entry)
        }
        return days
    }

    @ViewBuilder
    private func empty(for term: String) -> some View {
        if !term.isEmpty {
            ContentUnavailableView.search(text: term)
        } else if filter != .all {
            ContentUnavailableView {
                Label("Nothing of This Kind", systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button("Show All") { filter = .all }
            }
        } else if selectedDay != nil {
            ContentUnavailableView(
                "No Recordings", systemImage: "calendar", description: Text("Nothing was recorded on this day.")
            )
        } else {
            ContentUnavailableView {
                Label("No Recordings Yet", systemImage: "waveform")
            } description: {
                Text("Dictate in any app, or drop an audio or video file on the window.")
            }
        }
    }
}

private enum HomeDayTitle {
    /// "Today", "Yesterday", or the day, like "Thursday, December 17", with
    /// the year if it is not this one.
    static func text(for day: Date, today: Date) -> String {
        let calendar = Calendar.current
        if day == today { return String(localized: "Today") }
        if day == calendar.day(today, movedBy: -1, .day) { return String(localized: "Yesterday") }
        let format = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        return day.formatted(calendar.isDate(day, equalTo: today, toGranularity: .year) ? format : format.year())
    }
}

/// One day's recordings, under its title.
private struct HomeDaySection: View {
    let title: String
    let entries: [RecordingEntry]
    var onOpen: (OpenedRecording) -> Void

    var body: some View {
        Section {
            RecordingEntryList(entries: entries, onOpen: onOpen)
                .padding(.bottom, 22)
        } header: {
            RecordingDayTitle(title: title)
                .padding(.vertical, 6)
                // Rows pass under it while it is pinned.
                // Its background reaches up over the gap to the page's bar.
                .background {
                    Color.contentBackground
                        .padding(.horizontal, -RecordingRowMetrics.inset)
                        .padding(.top, -6)
                }
        }
    }
}
