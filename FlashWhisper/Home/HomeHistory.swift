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
    /// The start of the only day to list, or `nil` for every day.
    @Binding var selectedDay: Date?
    let today: Date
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
        let shown = showsSilent ? found : found.filter(\.hasSpeech)

        VStack(alignment: .leading, spacing: 14) {
            if let selectedDay {
                // What narrows the list, and the way back.
                Button { self.selectedDay = nil } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                        Text(selectedDay, format: .dateTime.weekday(.wide).month().day())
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
                .help("Show all days")
                .accessibilityLabel("Show All Days")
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
                            isShortened: selectedDay == nil && term.isEmpty,
                            onOpen: onOpen
                        )
                    }
                }
                .environment(\.recordingSearchTerm, term)
            }

            if shown.count < found.count {
                HStack(spacing: 6) {
                    Text("\(found.count - shown.count) recordings without speech are hidden.")
                        .foregroundStyle(.secondary)
                    Button("Show") { showsSilent = true }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(player)
        // The list that comes may not have the row that is playing.
        .onChange(of: selectedDay) { player.unload() }
        .onChange(of: search) { player.unload() }
        .onDisappear { player.unload() }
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
        } else if selectedDay != nil {
            ContentUnavailableView(
                "No Recordings", systemImage: "calendar", description: Text("Nothing was recorded on this day.")
            )
        } else {
            ContentUnavailableView(
                "No Recordings Yet", systemImage: "waveform",
                description: Text("Dictate in any app, record here, or drop an audio or video file on the window.")
            )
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

/// One day: the newest few, and the rest on request, so that a busy day does
/// not hide the days before it.
private struct HomeDaySection: View {
    let title: String
    let entries: [RecordingEntry]
    /// Whether a long day starts with only the newest few.
    let isShortened: Bool
    var onOpen: (OpenedRecording) -> Void

    @State private var isExpanded = false

    private static let shortCount = 5

    var body: some View {
        // Not for the sake of one or two more.
        let isLong = isShortened && entries.count > Self.shortCount + 2
        Section {
            VStack(spacing: 8) {
                RecordingEntryList(
                    entries: isLong && !isExpanded ? Array(entries.prefix(Self.shortCount)) : entries, onOpen: onOpen
                )

                if isLong {
                    Button(isExpanded ? "Show Less" : "Show All \(entries.count)") { isExpanded.toggle() }
                        .controlSize(.small)
                }
            }
            .padding(.bottom, 14)
        } header: {
            HStack {
                Text(verbatim: title)
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 12)
                Text(verbatim: "\(entries.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .accessibilityLabel("\(entries.count) recordings")
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            // Rows pass under it while it is pinned.
            .background(Color.contentBackground)
        }
    }
}
