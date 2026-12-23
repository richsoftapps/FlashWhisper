//
//  RecordingTitle.swift
//  FlashWhisper
//

import Foundation

nonisolated enum RecordingTitle {
    /// Whether `title` is only what kind of recording it is and when it was
    /// made, which is how recordings are named until the user renames them.
    static func isKindAndDate(_ title: String) -> Bool {
        let kinds = [String(localized: "Recording, \("")"), String(localized: "Meeting, \("")")]
        guard let kind = kinds.first(where: title.hasPrefix) else { return false }
        return isDate(title.dropFirst(kind.count))
    }

    /// The app of a call, from the title its recording gets by itself, like
    /// "Zoom, Dec 19, 2026 at 10:57 AM". `nil` for any other title, such as
    /// one the user gave.
    static func callApp(in title: String) -> String? {
        MeetingCallDetector.appNames.first { name in
            title.hasPrefix(name + ", ") && isDate(title.dropFirst(name.count + 2))
        }
    }

    private static func isDate(_ text: Substring) -> Bool {
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        guard let parsed = try? Date(String(text), strategy: format.parseStrategy) else { return false }
        // Parsing alone would also accept a title that goes on after the date.
        return parsed.formatted(format) == text
    }
}
