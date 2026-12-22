//
//  CalendarWeeks.swift
//  FlashWhisper
//

import Foundation

nonisolated extension Calendar {
    /// The whole weeks that the month of `date` is in. They begin and end with
    /// the days of the neighboring months that share them.
    func weeksOfMonth(around date: Date) -> DateInterval {
        guard let month = dateInterval(of: .month, for: date),
              let first = dateInterval(of: .weekOfYear, for: month.start),
              // The end of the month is the first moment of the next one.
              let last = dateInterval(of: .weekOfYear, for: month.end.addingTimeInterval(-1))
        else { return DateInterval(start: startOfDay(for: date), duration: 0) }
        return DateInterval(start: first.start, end: last.end)
    }

    /// The start of each day in `interval`.
    func days(in interval: DateInterval) -> [Date] {
        var days: [Date] = []
        var day = interval.start
        while day < interval.end {
            days.append(day)
            // By the calendar and not by 24 hours, for the days that clocks change.
            guard let next = date(byAdding: .day, value: 1, to: day) else { break }
            day = startOfDay(for: next)
        }
        return days
    }

    /// The start of the day that is `value` days, weeks or months from `day`.
    func day(_ day: Date, movedBy value: Int, _ component: Component) -> Date {
        date(byAdding: component, value: value, to: day).map(startOfDay) ?? day
    }
}
