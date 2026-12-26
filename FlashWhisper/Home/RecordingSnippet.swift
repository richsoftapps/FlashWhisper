//
//  RecordingSnippet.swift
//  FlashWhisper
//

import SwiftUI

extension EnvironmentValues {
    /// What a list of recordings is being searched for, or nothing.
    @Entry var recordingSearchTerm = ""
    /// Whether every row is a meeting, so that none needs to say it is one.
    @Entry var listsOnlyMeetings = false
}

/// The few lines of a recording that its row shows.
enum RecordingSnippet {
    /// The text of `recording`, or the note that has the match if the text does not.
    static func make(of recording: any SavedTranscript, matching term: String) -> AttributedString {
        let text = recording.transcript
        guard !term.isEmpty, !text.localizedCaseInsensitiveContains(term), recording.hasNote(containing: term),
              let mark = recording.bookmarks.first(where: { $0.note.localizedCaseInsensitiveContains(term) })
        else { return make(text, matching: term) }
        return AttributedString(String(localized: "Your note: ")) + make(mark.note, matching: term)
    }

    /// The start of `text`. While searching it starts shortly before the
    /// first match, which is marked, so that the row shows why it was found.
    static func make(_ text: String, matching term: String) -> AttributedString {
        guard !term.isEmpty, let match = text.range(of: term, options: .caseInsensitive, locale: .current) else {
            // A few lines are shown; an hour of text is not laid out for them.
            return AttributedString(String(text.prefix(300)))
        }
        var start = text.index(match.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        if start != text.startIndex {
            // From a whole word.
            let lead = text[start..<match.lowerBound]
            if let space = lead.firstIndex(where: \.isWhitespace) { start = text.index(after: space) }
        }
        var snippet = AttributedString((start == text.startIndex ? "" : "…") + line(text[start..<match.lowerBound]))
        var found = AttributedString(line(text[match]))
        found.backgroundColor = .yellow.opacity(0.4)
        snippet += found
        snippet += AttributedString(line(text[match.upperBound...].prefix(260)))
        return snippet
    }

    /// All of `title`, with the first match marked.
    static func title(_ title: String, matching term: String) -> AttributedString {
        guard !term.isEmpty, let match = title.range(of: term, options: .caseInsensitive, locale: .current) else {
            return AttributedString(title)
        }
        var found = AttributedString(title[match])
        found.backgroundColor = .yellow.opacity(0.4)
        return AttributedString(title[..<match.lowerBound]) + found + AttributedString(title[match.upperBound...])
    }

    /// A line break before the match would push it out of the row.
    private static func line(_ text: Substring) -> String {
        text.replacingOccurrences(of: "\n", with: " ")
    }
}
