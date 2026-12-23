import SwiftUI

/// A hit is one occurrence in the body. It can span rows or share a row with other hits.
/// The same ranges and speaker scope drive navigation, highlights and replacements.
nonisolated struct TranscriptSearch {
    struct Hit: Identifiable {
        let id: Int
        let row: Int
        let range: Range<String.Index>
        let cues: ClosedRange<Int>?
        let allowed: Bool
    }

    struct Fragment {
        let hit: Int
        let range: Range<String.Index>
    }

    let document: TranscriptDocument
    let term: String
    let speaker: Int?
    let rows: [Int]
    private(set) var hits: [Hit] = []
    private(set) var fragments: [Int: [Fragment]] = [:]
    private var ranges: [Int: Range<String.Index>] = [:]

    /// Original row IDs, including repeated visits to the same row.
    var matches: [Int] { hits.map(\.row) }

    init(segments: [Transcript.Segment], query: String, speaker: Int?, body: String? = nil) {
        let doc = TranscriptDocument(text: body ?? segments.map(\.text).joined(separator: " "), segments: segments)
        self.init(document: doc, query: query, speaker: speaker)
    }

    init(document: TranscriptDocument, query: String, speaker: Int?) {
        self.document = document
        self.speaker = speaker
        term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = document.parts
        let segments = document.segments
        var ids: [Int?] = []
        for (offset, part) in parts.enumerated() {
            // Negative IDs are display-only. Audio marker IDs stay unchanged.
            let id = part.segment ?? -offset - 1
            if let speaker, part.segment.flatMap({ segments[$0].speaker }) != speaker {
                ids.append(nil)
            } else {
                ids.append(id)
                ranges[id] = part.range
            }
        }
        rows = ids.compactMap { $0 }
        var cursor = 0
        for range in document.matches(for: term) {
            while cursor < parts.count, parts[cursor].range.upperBound <= range.lowerBound { cursor += 1 }
            var end = cursor
            while end < parts.count, parts[end].range.lowerBound < range.upperBound { end += 1 }
            guard cursor < end, let first = ids[cursor], !ids[cursor..<end].contains(nil) else { continue }
            let last = end - 1
            var cues: ClosedRange<Int>?
            let allowed: Bool
            if let a = parts[cursor].segment, let b = parts[last].segment {
                cues = a...b
                allowed = b - a == last - cursor && (a..<b).allSatisfy { i in
                    let left = segments[i], right = segments[i + 1]
                    return left.speaker == right.speaker && right.start - left.end <= 1
                }
            } else {
                allowed = cursor == last
            }
            let id = hits.count
            hits.append(Hit(id: id, row: first, range: range, cues: cues, allowed: allowed))
            for i in cursor..<end {
                guard let row = ids[i] else { continue }
                let piece = range.clamped(to: parts[i].range)
                fragments[row, default: []].append(Fragment(hit: id, range: piece))
            }
        }
    }

    @MainActor
    func highlighted(row: Int, current: Int?) -> AttributedString {
        guard let range = ranges[row] else { return AttributedString() }
        let body = document.text
        var cursor = range.lowerBound
        var result = AttributedString()
        for fragment in fragments[row] ?? [] {
            result += AttributedString(body[cursor..<fragment.range.lowerBound])
            var match = AttributedString(body[fragment.range])
            if fragment.hit == current {
                match.backgroundColor = .yellow
                match.foregroundColor = .black
                match.inlinePresentationIntent = .stronglyEmphasized
            } else {
                match.backgroundColor = .yellow.opacity(0.28)
            }
            result += match
            cursor = fragment.range.upperBound
        }
        result += AttributedString(body[cursor..<range.upperBound])
        return result
    }
}

/// Use an occurrence index independent of the audio marker, including for untimed passages.
@Observable
final class TranscriptFind {
    var query = "" { didSet { if query != oldValue { position = 0 } } }
    var speaker: Int? { didSet { if speaker != oldValue { position = 0 } } }
    /// Whether the user asked for the find bar.
    var isShown = false
    var expanded = false
    var replacement = ""
    /// Counts the times the cursor was asked into the find bar.
    private(set) var focusRequests = 0
    var fieldFocused = false
    private(set) var position = 0

    var handlesEscape: Bool { isShown || expanded || fieldFocused || !query.isEmpty }

    /// Also there while only one speaker is listed, or nothing would say why
    /// the rest of the transcript is missing.
    var isVisible: Bool { isShown || speaker != nil }

    func open(replacing: Bool = false) {
        isShown = true
        if replacing { expanded = true }
        focusRequests += 1
    }

    /// Shows what a list was searched for, leaving the cursor alone.
    func show(_ term: String) {
        query = term
        isShown = !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func close() {
        isShown = false
        expanded = false
        query = ""
        replacement = ""
        fieldFocused = false
    }

    func current(in search: TranscriptSearch) -> TranscriptSearch.Hit? {
        guard !search.hits.isEmpty else { return nil }
        return search.hits[min(position, search.hits.count - 1)]
    }

    func selectFirst() { position = 0 }

    func move(_ direction: Int, in search: TranscriptSearch) {
        guard let current = current(in: search) else { return }
        position = (current.id + direction + search.hits.count) % search.hits.count
    }

    func replaceCurrent(in search: TranscriptSearch, recording: any SavedTranscript,
                        history: CorrectionHistory, undoManager: UndoManager?) {
        guard let hit = current(in: search), hit.allowed else { return }
        let plan = TranscriptCorrection(search: search, replacement: replacement, only: hit.id)
        guard history.apply(plan, excluding: [], to: recording, undoManager: undoManager) else { return }
        // A replacement can contain the search term, or join two timed rows.
        // Resume beyond the inserted text even if it introduced new matches.
        let resume = search.document.text[..<hit.range.lowerBound].utf8.count + plan.replacement.utf8.count
        let updated = TranscriptSearch(document: recording.document, query: query, speaker: speaker)
        let body = updated.document.text
        position = updated.hits.firstIndex { body.utf8.distance(from: body.startIndex, to: $0.range.lowerBound) >= resume } ?? 0
    }
}
