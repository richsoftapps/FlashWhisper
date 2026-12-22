//
//  CalendarPopover.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// The button that opens a calendar to list only one day's recordings.
struct CalendarButton: View {
    @Binding var selectedDay: Date?
    let today: Date

    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            Image(systemName: "calendar")
                .foregroundStyle(selectedDay == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .frame(width: 26, height: 26)
                .background(.primary.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Choose a day")
        .accessibilityLabel("Choose a day")
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            CalendarPopover(selectedDay: $selectedDay, today: today) { isShown = false }
        }
    }
}

/// A month at a time, with a dot on each day that has recordings. A click
/// chooses a day and closes it; the arrow keys choose without closing.
private struct CalendarPopover: View {
    @Binding var selectedDay: Date?
    let today: Date
    var onClose: () -> Void

    /// A day of the month showing, which can be another than the chosen day's.
    @State private var month: Date
    @FocusState private var isGridFocused: Bool

    init(selectedDay: Binding<Date?>, today: Date, onClose: @escaping () -> Void) {
        _selectedDay = selectedDay
        self.today = today
        self.onClose = onClose
        _month = State(initialValue: selectedDay.wrappedValue ?? today)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.headline)
                Spacer(minLength: 12)
                ControlGroup {
                    Button("Previous Month", systemImage: "chevron.left") {
                        month = Calendar.current.day(month, movedBy: -1, .month)
                    }
                    Button("Next Month", systemImage: "chevron.right") {
                        month = Calendar.current.day(month, movedBy: 1, .month)
                    }
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.horizontal, 6)

            CalendarMonth(month: month, today: today, selectedDay: selectedDay) { choose($0) }
                .focusable()
                .focusEffectDisabled()
                .focused($isGridFocused)
                .onMoveCommand(perform: move)

            Divider()

            HStack {
                Button("Today") { choose(today) }
                    .disabled(selectedDay == today)
                Spacer(minLength: 12)
                Button("All Days") { choose(nil) }
                    .disabled(selectedDay == nil)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 280)
        .onAppear { isGridFocused = true }
    }

    private func choose(_ day: Date?) {
        selectedDay = day
        onClose()
    }

    /// The arrow keys: a day sideways, a week up and down.
    private func move(_ direction: MoveCommandDirection) {
        let calendar = Calendar.current
        let start = selectedDay ?? today
        let day: Date
        switch direction {
        case .left: day = calendar.day(start, movedBy: -1, .day)
        case .right: day = calendar.day(start, movedBy: 1, .day)
        case .up: day = calendar.day(start, movedBy: -1, .weekOfYear)
        case .down: day = calendar.day(start, movedBy: 1, .weekOfYear)
        @unknown default: return
        }
        selectedDay = day
        month = day
    }
}

/// The grid of a month, with the recordings its days have.
private struct CalendarMonth: View {
    let month: Date
    let today: Date
    let selectedDay: Date?
    var onSelect: (Date) -> Void

    @Query private var dictations: [Dictation]
    @Query private var files: [ImportedFile]

    init(month: Date, today: Date, selectedDay: Date?, onSelect: @escaping (Date) -> Void) {
        self.month = month
        self.today = today
        self.selectedDay = selectedDay
        self.onSelect = onSelect
        let weeks = Calendar.current.weeksOfMonth(around: month)
        let (start, end) = (weeks.start, weeks.end)
        _dictations = Query(filter: #Predicate<Dictation> { $0.createdAt >= start && $0.createdAt < end })
        _files = Query(filter: #Predicate<ImportedFile> { $0.importedAt >= start && $0.importedAt < end })
    }

    var body: some View {
        let dates = dictations.map(\.createdAt) + files.map(\.importedAt)
        CalendarGrid(
            month: month,
            today: today,
            selectedDay: selectedDay,
            counts: Dictionary(grouping: dates) { Calendar.current.startOfDay(for: $0) }.mapValues(\.count),
            onSelect: onSelect
        )
    }
}
