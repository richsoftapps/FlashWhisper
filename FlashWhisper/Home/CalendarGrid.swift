//
//  CalendarGrid.swift
//  FlashWhisper
//

import SwiftUI

/// The days of a month in rows of a week, under the names of the weekdays.
struct CalendarGrid: View {
    /// A day of the month to show, whose neighbors are dimmed.
    let month: Date
    let today: Date
    /// `nil` while no day is chosen.
    let selectedDay: Date?
    /// How many recordings each day has, by the start of the day.
    let counts: [Date: Int]
    var onSelect: (Date) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        let calendar = Calendar.current
        let days = calendar.days(in: calendar.weeksOfMonth(around: month))
        LazyVGrid(columns: Self.columns, spacing: 2) {
            // By position: the same days as ids again would hide the first week.
            ForEach(0..<min(7, days.count), id: \.self) { column in
                Text(days[column], format: .dateTime.weekday(.abbreviated))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            ForEach(days, id: \.self) { day in
                CalendarDay(
                    day: day,
                    count: counts[day] ?? 0,
                    isSelected: day == selectedDay,
                    isToday: day == today,
                    isDimmed: !calendar.isDate(day, equalTo: month, toGranularity: .month)
                ) {
                    onSelect(day)
                }
            }
        }
    }
}

private struct CalendarDay: View {
    let day: Date
    let count: Int
    let isSelected: Bool
    let isToday: Bool
    /// Whether it belongs to the month before or after.
    let isDimmed: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                    .font(.callout.weight(isSelected || isToday ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Circle()
                    .fill(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .frame(width: 4, height: 4)
                    .opacity(count > 0 ? 1 : 0)
            }
            .frame(width: 30, height: 30)
            .background {
                if isSelected {
                    Circle().fill(.tint)
                } else if isHovered {
                    Circle().fill(.primary.opacity(0.07))
                }
            }
            .overlay {
                if isToday, !isSelected {
                    Circle().strokeBorder(.tint, lineWidth: 1.5)
                }
            }
            .opacity(isDimmed ? 0.35 : 1)
            // The whole cell, not just the circle, takes the click.
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue("\(count) recordings")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
