//
//  SpeakerEditing.swift
//  FlashWhisper
//

import Foundation

/// The corrections a user makes after speakers have been told apart: merging
/// two speakers that are one person, and moving a segment to another speaker.
///
/// After each one the speakers in use are numbered 0, 1, 2… again, so nobody
/// is left in the list without a single line.
nonisolated enum SpeakerEditing {
    /// Gives everything `source` says to `target`. `target` keeps its name,
    /// or takes the name of `source` if it has none.
    static func merge(
        _ source: Int, into target: Int, segments: inout [Transcript.Segment], names: inout [Int: String]
    ) {
        guard source != target else { return }
        for index in segments.indices where segments[index].speaker == source {
            segments[index].speaker = target
        }
        let targetName = names[target]?.trimmingCharacters(in: .whitespaces) ?? ""
        if targetName.isEmpty, let sourceName = names[source] {
            names[target] = sourceName
        }
        names[source] = nil
        renumber(&segments, names: &names)
    }

    /// Moves the segment at `index` to `speaker`, which can be one past the
    /// last speaker to make a new one.
    static func assign(
        _ speaker: Int, toSegmentAt index: Int, segments: inout [Transcript.Segment], names: inout [Int: String]
    ) {
        guard segments.indices.contains(index), speaker >= 0, segments[index].speaker != speaker else { return }
        segments[index].speaker = speaker
        renumber(&segments, names: &names)
    }

    /// The part of the audio to play so the user can hear who a speaker is:
    /// their longest segment, cut to a few seconds.
    static func sample(of speaker: Int, in segments: [Transcript.Segment]) -> (start: TimeInterval, end: TimeInterval)? {
        let longest = segments
            .filter { $0.speaker == speaker }
            .max { $0.end - $0.start < $1.end - $1.start }
        guard let longest else { return nil }
        return (longest.start, min(longest.end, longest.start + 8))
    }

    /// Closes the gaps in the numbering left by a speaker with no segments,
    /// keeping the others in order, and drops the names of the ones removed.
    private static func renumber(_ segments: inout [Transcript.Segment], names: inout [Int: String]) {
        let used = Set(segments.compactMap(\.speaker)).sorted()
        let numbers = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, $0) })
        for index in segments.indices {
            segments[index].speaker = segments[index].speaker.flatMap { numbers[$0] }
        }
        var renumbered: [Int: String] = [:]
        for (speaker, name) in names {
            if let number = numbers[speaker] { renumbered[number] = name }
        }
        names = renumbered
    }
}

extension SpeakerRecording {
    func renameSpeaker(_ speaker: Int, to name: String) {
        var names = speakerNames
        names[speaker] = name.isEmpty ? nil : name
        speakerNames = names
    }

    func mergeSpeaker(_ source: Int, into target: Int) {
        var segments = segments
        var names = speakerNames
        SpeakerEditing.merge(source, into: target, segments: &segments, names: &names)
        self.segments = segments
        speakerNames = names
    }

    func assignSegment(at index: Int, to speaker: Int) {
        var segments = segments
        var names = speakerNames
        SpeakerEditing.assign(speaker, toSegmentAt: index, segments: &segments, names: &names)
        self.segments = segments
        speakerNames = names
    }
}
