import Foundation
import Observation
import SwiftData

/// Preview and apply the same non-overlapping matches, including untimed text.
nonisolated struct TranscriptCorrection: Identifiable {
    let id = UUID()
    typealias Match = TranscriptSearch.Hit

    let document: TranscriptDocument
    let term: String
    let replacement: String
    let matches: [Match]
    let speaker: Int?

    init(document: TranscriptDocument, term: String, replacement: String, speaker: Int? = nil) {
        self.init(search: TranscriptSearch(document: document, query: term, speaker: speaker), replacement: replacement)
    }

    init(search: TranscriptSearch, replacement: String, only id: Int? = nil) {
        document = search.document
        term = search.term
        speaker = search.speaker
        let replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        self.replacement = replacement
        matches = search.hits.filter { hit in
            (id == nil || hit.id == id) && search.document.text[hit.range] != replacement
        }
    }

    func selected(excluding excluded: Set<Int>) -> [Match] {
        matches.filter { $0.allowed && !excluded.contains($0.id) }
    }

    /// Only coalesce cues touched by one replacement crossing a timing cut.
    /// All other timing, speaker labels and text remain as they were.
    func result(excluding excluded: Set<Int>) -> Transcript {
        let selected = selected(excluding: excluded)
        let text = document.text
        func rewrite(_ range: Range<String.Index>, matches: ArraySlice<Match>) -> String {
            var result = ""
            var cursor = range.lowerBound
            for match in matches {
                result += text[cursor..<match.range.lowerBound]
                result += replacement
                cursor = match.range.upperBound
            }
            result += text[cursor..<range.upperBound]
            return result
        }
        let timed = selected.filter { $0.cues != nil }
        var segments: [Transcript.Segment] = []
        var next = 0, i = 0
        while i < timed.count {
            guard let cues = timed[i].cues, let left = document.anchors[cues.lowerBound] else { break }
            var end = cues.upperBound, j = i + 1
            while j < timed.count, let more = timed[j].cues, more.lowerBound <= end {
                end = max(end, more.upperBound)
                j += 1
            }
            guard let right = document.anchors[end] else { break }
            segments += document.segments[next..<cues.lowerBound]
            var line = document.segments[cues.lowerBound]
            line.text = rewrite(left.lowerBound..<right.upperBound, matches: timed[i..<j])
            line.end = document.segments[cues.lowerBound...end].map(\.end).max() ?? line.end
            segments.append(line)
            next = end + 1
            i = j
        }
        segments += document.segments[next...]
        return Transcript(text: rewrite(text.startIndex..<text.endIndex, matches: selected[...]), segments: segments)
    }
}

/// Per-open-document history. No correction text goes into preferences.
@Observable
final class CorrectionHistory {
    struct Pair: Hashable {
        let term: String
        let replacement: String

        /// Isolate a single changed phrase from an inline cue edit.
        static func change(from original: String, to edited: String) -> Pair? {
            let before = original.split(whereSeparator: \.isWhitespace)
            let after = edited.split(whereSeparator: \.isWhitespace)
            let start = zip(before, after).prefix(while: { $0 == $1 }).count
            let end = zip(before.dropFirst(start).reversed(), after.dropFirst(start).reversed())
                .prefix(while: { $0 == $1 }).count
            let punctuation = CharacterSet.punctuationCharacters
            let term = before.dropFirst(start).dropLast(end).joined(separator: " ").trimmingCharacters(in: punctuation)
            let replacement = after.dropFirst(start).dropLast(end).joined(separator: " ").trimmingCharacters(in: punctuation)
            guard !term.isEmpty, !replacement.isEmpty, term != replacement else { return nil }
            return Pair(term: term, replacement: replacement)
        }

        var isNameCandidate: Bool {
            [term, replacement].allSatisfy { value in
                (1...48).contains(value.count) && value.contains(where: \.isLetter)
                    && value.split(whereSeparator: \.isWhitespace).count <= 4
                    && value.allSatisfy { $0.isLetter || $0.isNumber || " -.+&".contains($0) }
            }
        }
    }

    private struct Change {
        let id = UUID()
        let before: Transcript
        let after: Transcript
        var pair: Pair?
        var count = 1
        /// What to say about it, if it did not change the text.
        var summary: String?
        /// The names of the speakers before and after, if it renumbered them.
        /// Otherwise names given since are left alone.
        var names: (before: [Int: String], after: [Int: String])?
    }

    /// How many changes can be undone. Correcting the speakers takes one for
    /// every passage.
    private static let limit = 30

    private var history: [Change] = []
    private var counts: [Pair: Int] = [:]
    var suggestion: Pair?
    var error: String?
    var lastCount: Int? { history.last?.count }
    var lastSummary: String? { history.last?.summary }

    @discardableResult
    func apply(_ preview: TranscriptCorrection, excluding excluded: Set<Int>, to recording: any SavedTranscript,
               undoManager: UndoManager? = nil) -> Bool {
        let count = preview.selected(excluding: excluded).count
        let before = Transcript(text: preview.document.text, segments: preview.document.segments)
        guard count > 0, !preview.replacement.isEmpty, matches(before, recording) else { return false }
        let after = preview.result(excluding: excluded)
        recording.transcript = after.text
        recording.segments = after.segments
        let pair = Pair(term: preview.term, replacement: preview.replacement)
        remember(Change(before: before, after: after, pair: pair, count: count), for: recording, undoManager: undoManager)
        return true
    }

    func edit(_ recording: any SavedTranscript, index: Int, text: String, undoManager: UndoManager? = nil) {
        let before = Self.state(of: recording)
        guard before.segments.indices.contains(index) else { return }
        let original = recording.document.displaySegment(at: index).text
        recording.replaceSegment(at: index, with: text)
        let after = Self.state(of: recording)
        guard before != after else { return }
        let pair = before.text == after.text ? nil : Pair.change(from: original, to: text)
        remember(Change(before: before, after: after, pair: pair, count: 1), for: recording, undoManager: undoManager)
    }

    /// Moves the segment at an index to another speaker.
    func assign(_ recording: any SavedTranscript, index: Int, to speaker: Int, undoManager: UndoManager? = nil) {
        // A menu can outlive the line it was opened on.
        guard recording.segments.indices.contains(index) else { return }
        change(recording, undoManager: undoManager) {
            recording.assignSegment(at: index, to: speaker)
            // Their number can be another one now.
            guard let speaker = recording.segments[index].speaker else { return nil }
            return String(localized: "Moved one passage to \(SpeakerStyle.name(for: speaker, in: recording.speakerNames))")
        }
    }

    /// Gives everything one speaker says to another.
    func mergeSpeaker(_ recording: any SavedTranscript, _ source: Int, into target: Int, undoManager: UndoManager? = nil) {
        let names = recording.speakerNames
        change(recording, undoManager: undoManager) {
            recording.mergeSpeaker(source, into: target)
            return String(localized: "Merged \(SpeakerStyle.name(for: source, in: names)) into \(SpeakerStyle.name(for: target, in: names))")
        }
    }

    /// Joins the segment at an index to the one before it.
    func mergeUp(_ recording: any SavedTranscript, index: Int, undoManager: UndoManager? = nil) {
        change(recording, undoManager: undoManager) {
            recording.mergeSegmentWithPrevious(at: index)
            return String(localized: "Merged two passages")
        }
    }

    /// - Parameter body: Makes the change, and says what it was.
    private func change(_ recording: any SavedTranscript, undoManager: UndoManager?, _ body: () -> String?) {
        let before = Self.state(of: recording)
        let names = recording.speakerNames
        let summary = body()
        let after = Self.state(of: recording)
        guard before != after else { return }
        let renamed = recording.speakerNames
        remember(
            Change(before: before, after: after, summary: summary, names: names == renamed ? nil : (names, renamed)),
            for: recording, undoManager: undoManager
        )
    }

    private static func state(of recording: any SavedTranscript) -> Transcript {
        Transcript(text: recording.transcript, segments: recording.segments)
    }

    private var actionName: String { String(localized: "Transcript Edit") }

    private func remember(_ change: Change, for recording: any SavedTranscript, undoManager: UndoManager?) {
        history.append(change)
        if history.count > Self.limit { history.removeFirst() }
        // Keep the full snapshots in the bounded history, not in the window's undo stack.
        undoManager?.registerUndo(withTarget: self) { [weak recording, weak undoManager, id = change.id] target in
            guard let recording, !recording.isDeleted, target.history.last?.id == id else { return }
            target.restore(recording, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
        suggestion = nil
        guard let pair = change.pair, pair.isNameCandidate else { return }
        let prior = counts[pair, default: 0]
        counts[pair] = prior + change.count
        if prior < 2 && prior + change.count >= 2 {
            suggestion = dictionaryPair(for: pair, in: recording.modelContext)
        }
    }

    /// Vocabulary runs once on raw recognition. For "이 Notion" corrected to
    /// "이노션", offer "이 노션" if an existing rule actually explains that spacing.
    private func dictionaryPair(for pair: Pair, in context: ModelContext?) -> Pair {
        guard pair.term.contains(" "), let context,
              let words = try? context.fetch(FetchDescriptor<VocabularyWord>()) else { return pair }
        let compact = pair.replacement.filter { !$0.isWhitespace }
        for word in words where !word.replacement.isEmpty && pair.term.contains(word.replacement) {
            let source = pair.term.replacingOccurrences(of: word.replacement, with: word.term)
            if source.filter({ !$0.isWhitespace }) == compact,
               context.vocabularyReplacer().apply(to: source) == pair.term {
                return Pair(term: source, replacement: pair.replacement)
            }
        }
        return pair
    }

    private func matches(_ state: Transcript, _ recording: any SavedTranscript) -> Bool {
        state.text == recording.transcript && state.segments == recording.segments
    }

    func canUndo(_ recording: any SavedTranscript) -> Bool {
        guard let last = history.last else { return false }
        return matches(last.after, recording) && (last.names == nil || last.names?.after == recording.speakerNames)
    }

    func undo(_ recording: any SavedTranscript, undoManager: UndoManager? = nil) {
        guard canUndo(recording) else { return }
        if let undoManager, undoManager.canUndo, undoManager.undoActionName == actionName {
            undoManager.undo()
        } else {
            restore(recording, undoManager: nil)
        }
    }

    private func restore(_ recording: any SavedTranscript, undoManager: UndoManager?) {
        guard canUndo(recording), let last = history.popLast() else { return }
        recording.transcript = last.before.text
        recording.segments = last.before.segments
        if let names = last.names { recording.speakerNames = names.before }
        if let pair = last.pair, pair.isNameCandidate { counts[pair, default: 0] -= last.count }
        suggestion = nil
        undoManager?.registerUndo(withTarget: self) { [weak recording, weak undoManager] target in
            guard let recording, !recording.isDeleted, target.matches(last.before, recording),
                  last.names == nil || last.names?.before == recording.speakerNames else { return }
            recording.transcript = last.after.text
            recording.segments = last.after.segments
            if let names = last.names { recording.speakerNames = names.after }
            target.remember(last, for: recording, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    func addToVocabulary(_ pair: Pair, in context: ModelContext) {
        do {
            let words = try context.fetch(FetchDescriptor<VocabularyWord>())
            let key = VocabularyReplacer.key(for: pair.term)
            guard !words.contains(where: { VocabularyReplacer.key(for: $0.term) == key }) else {
                error = String(localized: "This term already exists. Edit it in Dictionary.")
                return
            }
            let word = VocabularyWord(term: pair.term, replacement: pair.replacement)
            context.insert(word)
            do { try context.save() } catch {
                context.delete(word)
                throw error
            }
            suggestion = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
