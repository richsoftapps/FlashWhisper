//
//  SegmentEditing.swift
//  FlashWhisper
//

import Foundation

/// Changes to the timed segments of a transcript made by hand: correcting a
/// segment's text, splitting it, and joining it to the one before.
nonisolated enum SegmentEditing {
    /// Puts one segment per line of `lines` in place of the segment at
    /// `index`. One line corrects the text; more split the segment.
    ///
    /// The model gives no time for each word, so the segment's time is shared
    /// out by the length of each line. All parts keep its speaker.
    static func replace(segmentAt index: Int, withLines lines: [String], in segments: inout [Transcript.Segment]) {
        let lines = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard segments.indices.contains(index), !lines.isEmpty else { return }
        let old = segments[index]
        let total = Double(lines.reduce(0) { $0 + $1.count })
        var parts: [Transcript.Segment] = []
        var start = old.start
        for (number, line) in lines.enumerated() {
            // The last part ends exactly where the segment did.
            let end = number == lines.count - 1
                ? old.end
                : start + (old.end - old.start) * Double(line.count) / total
            parts.append(Transcript.Segment(text: line, start: start, end: end, speaker: old.speaker))
            start = end
        }
        segments.replaceSubrange(index...index, with: parts)
    }

    /// Joins the segment at `index` to the end of the one before it, which
    /// keeps its speaker.
    /// - Parameter separator: What goes between the two texts.
    static func mergeWithPrevious(at index: Int, separator: String, in segments: inout [Transcript.Segment]) {
        guard index > 0, segments.indices.contains(index) else { return }
        segments[index - 1].text += separator + segments[index].text
        segments[index - 1].end = max(segments[index - 1].end, segments[index].end)
        segments.remove(at: index)
    }
}

extension ImportedFile {
    /// Whether this was recorded as a meeting, and not imported as a file.
    var isMeeting: Bool { audioFileName.hasPrefix(ImportedAudioStore.meetingPrefix) }
}

extension SavedTranscript {

    /// What goes between two pieces of this transcript: nothing in languages
    /// written without spaces, a space otherwise.
    private var separator: String {
        CohereAudio.looksSpaceless(transcript) ? "" : " "
    }

    /// Replaces the segment at `index` with one segment per line of `text`.
    func replaceSegment(at index: Int, with text: String) {
        var segments = segments
        guard segments.indices.contains(index) else { return }
        let before = segments[index].text
        SegmentEditing.replace(
            segmentAt: index, withLines: text.components(separatedBy: .newlines), in: &segments
        )
        self.segments = segments
        // A split alone leaves the words as they were. A correction has to
        // reach the full text too, which is kept apart from the segments.
        let lines = text.components(separatedBy: .newlines)
        let splitOnly = lines.count > 1 && (lines.joined() == before ||
            lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: separator) == before)
        if !splitOnly, text != before {
            transcript = segments.map(\.text).joined(separator: separator)
        }
    }

    func mergeSegmentWithPrevious(at index: Int) {
        var segments = segments
        SegmentEditing.mergeWithPrevious(at: index, separator: separator, in: &segments)
        self.segments = segments
    }
}
