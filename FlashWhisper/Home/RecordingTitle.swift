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
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        let date = String(title.dropFirst(kind.count))
        guard let parsed = try? Date(date, strategy: format.parseStrategy) else { return false }
        // Parsing alone would also accept a title that goes on after the date.
        return parsed.formatted(format) == date
    }
}
