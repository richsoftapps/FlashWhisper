import Foundation

/// An edit applies only while the source quote, offset and classification still match.
nonisolated struct MeetingReview: Codable, Equatable, Sendable {
    struct Key: Codable, Hashable, Sendable {
        let time: TimeInterval?
        let quote: String
        let speaker: Int?
        let kind: TranscriptBookmark.Kind
        // Optional so existing reviews stored before occurrence tracking still decode.
        var occurrence: Int?
        var bookmarkID: UUID?
    }
    let key: Key
    /// A nil value excludes this suggestion.
    var text: String?
}

/// Extractive notes. Quotes point to the original turn, even without a generative model.
nonisolated struct MeetingNotes: Sendable {
    struct Item: Sendable, Identifiable {
        let index: Int
        let time: TimeInterval?
        let speaker: String?
        var text: String
        var reviewKey: MeetingReview.Key?
        var confirmed = false
        var quote: String { reviewKey?.quote ?? text }
        struct ID: Hashable {
            let row: Int
            let sentence: Int
            let review: MeetingReview.Key?
        }
        var sentence = 0
        var id: ID { ID(row: index, sentence: sentence, review: reviewKey) }

        var source: String {
            guard let time else { return String(localized: "No timing") }
            let clock = Duration.seconds(max(0, time.rounded(.down)))
                .formatted(.time(pattern: time >= 3600 ? .hourMinuteSecond : .minuteSecond))
            return [clock, speaker].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// Only intentional marks and reviewed suggestions belong in the transcript.
    struct Marker: Hashable, Sendable {
        let kind: TranscriptBookmark.Kind
        let confirmed: Bool
    }

    /// What the user wrote, as opposed to what was found in the transcript.
    let own: [Item]
    let summary: [Item]
    let decisions: [Item]
    let actions: [Item]
    let excluded: [Item]
    let confirmed: [Item]
    let markers: [Int: [Marker]]

    private static let stop: Set<String> = [
        "the", "and", "this", "that", "are", "for", "with", "from", "can", "you", "있습니다", "그리고",
        "합니다", "그래서", "있는", "제가", "저희", "네", "그럼", "그런데"
    ]

    private struct Passage {
        let index: Int
        let time: TimeInterval?
        let speaker: Int?
        var text: String
        let marks: [TranscriptBookmark]

        /// A manual mark overrides the corresponding sentence only. Two marks in
        /// one long recognition window can describe two independent obligations.
        func assignments(for kinds: [TranscriptBookmark.Kind?]) -> [Int: [TranscriptBookmark]] {
            var result: [Int: [TranscriptBookmark]] = [:]
            for mark in marks {
                let matching = kinds.indices.filter { kinds[$0] == mark.kind }
                let index = matching.first { result[$0] == nil }
                    ?? matching.first
                    ?? kinds.indices.first { kinds[$0] == nil && result[$0] == nil }
                    ?? kinds.indices.first { result[$0] == nil }
                    ?? 0
                result[index, default: []].append(mark)
            }
            return result
        }
    }

    private static func passages(_ segments: [Transcript.Segment], text: String?,
                                 marks: [TranscriptBookmark]) -> [Passage] {
        let typed = marks.filter { $0.kind != .bookmark }.sorted { $0.time < $1.time }
        let marked = Dictionary(grouping: typed) { $0.index(in: segments) }
        var passages: [Passage] = []
        func append(_ i: Int, separator: String? = " ") {
            let segment = segments[i]
            if i > 0, let separator, let previous = passages.last, previous.index == i - 1,
               previous.speaker == segment.speaker, previous.marks.isEmpty, marked[i] == nil,
               segment.start - segments[i - 1].end <= 1,
               MeetingNoteClassifier.continues(previous.text, with: segment.text) {
                passages[passages.count - 1].text += separator + segment.text
                return
            }
            passages.append(Passage(index: i, time: segment.start, speaker: segment.speaker,
                                    text: segment.text, marks: marked[i] ?? []))
        }
        if let text, !text.isEmpty {
            let doc = TranscriptDocument(text: text, segments: segments)
            // Do not duplicate a whole transcript if the engine rewrote its timed text.
            if doc.anchors.allSatisfy({ $0 != nil }) {
                for (offset, part) in doc.parts.enumerated() {
                    if let i = part.segment { append(i, separator: doc.separator(before: i)) }
                    else {
                        passages.append(Passage(index: -offset - 1, time: nil, speaker: nil,
                                                text: String(text[part.range]), marks: []))
                    }
                }
            } else {
                for i in segments.indices { append(i) }
            }
        } else {
            for i in segments.indices { append(i) }
        }
        // No timed speech can be safely inferred from a bookmark alone.
        for mark in marked[nil] ?? [] {
            passages.append(Passage(index: -1, time: mark.time, speaker: nil, text: "", marks: [mark]))
        }
        return passages
    }

    init(segments: [Transcript.Segment], names: [Int: String], marks: [TranscriptBookmark],
         reviews: [MeetingReview] = [], transcript: String? = nil) {
        own = marks.filter { $0.kind == .bookmark && !$0.note.isEmpty }.sorted { $0.time < $1.time }.enumerated().map {
            Item(index: $1.index(in: segments) ?? -1, time: $1.time, speaker: nil, text: $1.note, sentence: $0)
        }
        let reviewMap = Dictionary(reviews.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        var occurrences: [MeetingReview.Key: Int] = [:]
        var items: [Item] = [], decisions: [Item] = [], actions: [Item] = [], excluded: [Item] = []
        var terms: [Set<String>] = []
        var counts: [String: Int] = [:]
        for passage in Self.passages(segments, text: transcript, marks: marks) {
            var statements = MeetingNoteClassifier.statements(in: passage.text)
            if statements.isEmpty, !passage.marks.isEmpty { statements = [""] }
            let kinds = statements.map(MeetingNoteClassifier.classify)
            let assigned = passage.assignments(for: kinds)
            let name = passage.speaker.map { SpeakerStyle.name(for: $0, in: names) }
            for (number, text) in statements.enumerated() {
                let item = Item(index: passage.index, time: passage.time, speaker: name, text: text, sentence: number)
                // What is listed as an action or a decision is not said twice.
                let includeInSummary = assigned[number] == nil && kinds[number] == nil
                func add(_ kind: TranscriptBookmark.Kind, mark: TranscriptBookmark? = nil) {
                    var key = MeetingReview.Key(time: passage.time, quote: text, speaker: passage.speaker, kind: kind)
                    let legacy = key
                    let occurrence = occurrences[key, default: 0]
                    occurrences[key] = occurrence + 1
                    if let mark { key.bookmarkID = mark.id }
                    else if occurrence > 0 { key.occurrence = occurrence }
                    if mark?.note.isEmpty == true, occurrence == 0, reviewMap[legacy]?.text != nil, reviewMap[key] == nil {
                        key = legacy
                    }
                    var suggestion = Item(index: item.index, time: mark?.time ?? item.time, speaker: name,
                                          text: text, reviewKey: key, sentence: number)
                    if let note = mark?.note.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                        suggestion.text = note
                    }
                    if suggestion.text.isEmpty { suggestion.text = kind.title }
                    if let review = reviewMap[key] {
                        guard let edited = review.text else {
                            excluded.append(suggestion)
                            return
                        }
                        suggestion.text = edited
                        suggestion.confirmed = true
                    }
                    if kind == .decision { decisions.append(suggestion) }
                    else { actions.append(suggestion) }
                }
                if let manual = assigned[number] {
                    for mark in manual { add(mark.kind, mark: mark) }
                } else if let kind = kinds[number] {
                    add(kind)
                }
                guard includeInSummary, !text.isEmpty else { continue }
                items.append(item)
                let words = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
                    .filter { $0.count >= 2 && !Self.stop.contains($0) })
                terms.append(words)
                for word in words { counts[word, default: 0] += 1 }
            }
        }

        // Pick representative quotes from successive sections, weighted by repeated topic words.
        let sections = min(5, max(1, Int(ceil(sqrt(Double(items.count))))))
        var best: [Int: (item: Item, score: Double)] = [:]
        for (i, item) in items.enumerated() {
            let topic = terms[i].reduce(0.0) { $0 + log(Double(counts[$1, default: 1])) }
            let length = min(1.0, Double(item.text.count) / 28)
            let score = length + topic / Double(max(1, terms[i].count))
            let section = i * sections / items.count
            if score > (best[section]?.score ?? -1) { best[section] = (item, score) }
        }
        summary = best.keys.sorted().compactMap { best[$0]?.item }
        self.decisions = decisions
        self.actions = actions
        self.excluded = excluded
        let active = actions + decisions
        confirmed = active.filter(\.confirmed)
        var markers: [Int: [Marker]] = [:]
        for item in active {
            guard let key = item.reviewKey, item.confirmed || key.bookmarkID != nil,
                  item.index >= 0 || item.time == nil else { continue }
            let marker = Marker(kind: key.kind, confirmed: item.confirmed)
            if markers[item.index]?.contains(marker) != true {
                markers[item.index, default: []].append(marker)
            }
        }
        self.markers = markers
    }

    var markdown: String {
        func group(_ title: String, _ items: [Item], checkboxes: Bool = false) -> String {
            guard !items.isEmpty else { return "" }
            return "## \(title)\n\n" + items.map {
                "- " + (checkboxes ? "[ ] " : "") + "\($0.text)  (\($0.source))"
            }.joined(separator: "\n") + "\n\n"
        }
        return group(String(localized: "Your notes"), own)
            + group(String(localized: "Key lines"), summary)
            + group(String(localized: "Decisions"), decisions)
            + group(String(localized: "Action items"), actions, checkboxes: true)
    }
}
