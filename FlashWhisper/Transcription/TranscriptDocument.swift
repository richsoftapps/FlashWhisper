import Foundation

/// A recognizer may time only part of the text or split a word between cues.
/// Ranges belong to the original body. Gaps have no speaker or audio offset.
nonisolated struct TranscriptDocument {
    struct Part {
        let range: Range<String.Index>
        let segment: Int?
    }

    let text: String
    let segments: [Transcript.Segment]
    let parts: [Part]
    let anchors: [Range<String.Index>?]

    init(text: String, segments: [Transcript.Segment]) {
        self.text = text
        self.segments = segments
        var parts: [Part] = []
        var anchors = [Range<String.Index>?](repeating: nil, count: segments.count)
        var cursor = text.startIndex
        func gap(until end: String.Index) {
            let gap = text[cursor..<end]
            if let first = gap.firstIndex(where: { !$0.isWhitespace }),
               let last = gap.lastIndex(where: { !$0.isWhitespace }) {
                parts.append(Part(range: first..<text.index(after: last), segment: nil))
            }
        }
        // Walk the source once in the common case. Keep original indices so
        // whitespace differences in either direction never shift an edit.
        let positions = text.indices.filter { !text[$0].isWhitespace }
        var position = 0
        for (i, segment) in segments.enumerated() {
            let line = segment.text.filter { !$0.isWhitespace }
            guard let first = line.first else { continue }
            let length = line.count
            var candidate = position
            var found: Range<String.Index>?
            while candidate < positions.count {
                if text[positions[candidate]] == first {
                    let end = candidate + length
                    guard end <= positions.count else { break }
                    if zip(positions[candidate..<end], line).allSatisfy({ text[$0] == $1 }) {
                        found = positions[candidate]..<text.index(after: positions[end - 1])
                        position = end
                        break
                    }
                }
                candidate += 1
            }
            guard let range = found else { continue }
            gap(until: range.lowerBound)
            parts.append(Part(range: range, segment: i))
            anchors[i] = range
            cursor = range.upperBound
        }
        gap(until: text.endIndex)
        self.parts = parts
        self.anchors = anchors
    }

    func displaySegment(at index: Int) -> Transcript.Segment {
        var cue = segments[index]
        if let range = anchors[index] { cue.text = String(text[range]) }
        return cue
    }

    func separator(before i: Int) -> String? {
        guard i > 0, anchors.indices.contains(i), let left = anchors[i - 1], let right = anchors[i] else { return nil }
        let between = text[left.upperBound..<right.lowerBound]
        return between.allSatisfy(\.isWhitespace) ? String(between) : nil
    }

    var omittedSentences: Int {
        var count = 0
        for part in parts {
            if let i = part.segment, TranscriptExport.isValidCue(segments[i]) { continue }
            text.enumerateSubstrings(in: part.range, options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
                if text[range].contains(where: { $0.isLetter || $0.isNumber }) { count += 1 }
            }
        }
        return count
    }

    /// Interleave unlabelled passages and speaker turns. Keep mid-word cuts
    /// together in text formats without changing any of the subtitle cues.
    func render(separator: String = "\n\n", timed: ([Transcript.Segment]) -> String,
                untimed: (String) -> String = { $0 }) -> String {
        var blocks: [String] = []
        var run: [Transcript.Segment] = []
        func flush() {
            if !run.isEmpty { blocks.append(timed(run)); run.removeAll(keepingCapacity: true) }
        }
        for part in parts {
            let line = String(text[part.range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let i = part.segment else {
                flush()
                blocks.append(untimed(line))
                continue
            }
            var segment = segments[i]
            segment.text = line
            if !run.isEmpty, self.separator(before: i) == "", run.last?.speaker == segment.speaker {
                run[run.count - 1].text += line
                run[run.count - 1].end = segment.end
            } else {
                run.append(segment)
            }
        }
        flush()
        return blocks.joined(separator: separator)
    }

    func matches(for term: String) -> [Range<String.Index>] {
        guard !term.isEmpty else { return [] }
        var matches: [Range<String.Index>] = []
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let hit = text.range(of: term, options: .caseInsensitive, range: cursor..<text.endIndex, locale: .current),
              !hit.isEmpty {
            matches.append(hit)
            cursor = hit.upperBound
        }
        return matches
    }
}

extension SavedTranscript {
    var document: TranscriptDocument { TranscriptDocument(text: transcript, segments: segments) }
}
