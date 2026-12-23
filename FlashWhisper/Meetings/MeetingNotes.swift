import Foundation

/// Extractive notes. Quotes point to the original turn, even without a generative model.
nonisolated struct MeetingNotes: Sendable {
    struct Item: Sendable, Identifiable {
        let index: Int
        let time: TimeInterval
        let speaker: String?
        let text: String
        var id: Int { index }

        var source: String {
            let clock = Duration.seconds(max(0, time.rounded(.down)))
                .formatted(.time(pattern: time >= 3600 ? .hourMinuteSecond : .minuteSecond))
            return [clock, speaker].compactMap { $0 }.joined(separator: " · ")
        }
    }

    let summary: [Item]
    let decisions: [Item]
    let actions: [Item]

    private static let decision = [
        "결정했", "결정합", "결정됐", "결정되었", "하기로", "가기로", "하기로 했", "확정했", "확정합", "확정됐",
        "합의했", "진행하죠", "승인했", "채택했", "결론은", "we decided", "we agreed", "we approved",
        "the decision is", "decided to", "let's go with", "settled on", "approved the", "agreed to"
    ]
    private static let action = [
        "까지 해", "하겠습니다", "할게요", "할께요", "해 주세요", "해주세요", "부탁드", "부탁해", "해야 합니다",
        "해야 해", "해야 돼", "하기 바랍니다", "주세요", "보낼게", "보내겠습니다", "공유할", "담당은", "다음 할 일",
        "i'll ", "i’ll ", "i will ", "we will ", "we'll ", "we’ll ", "please ", "can you ", "could you ",
        "need to ", "needs to ", "action item", "follow up with", "will send", "will share", "will review"
    ]
    private static let stop: Set<String> = [
        "the", "and", "this", "that", "are", "for", "with", "from", "can", "you", "있습니다", "그리고",
        "합니다", "그래서", "있는", "제가", "저희", "네", "그럼", "그런데"
    ]

    init(segments: [Transcript.Segment], names: [Int: String], marks: [TranscriptBookmark]) {
        var marked: [Int: TranscriptBookmark.Kind] = [:]
        for mark in marks {
            if let index = mark.index(in: segments) { marked[index] = mark.kind }
        }
        var items: [Item] = [], decisions: [Item] = [], actions: [Item] = []
        var terms: [Set<String>] = []
        var counts: [String: Int] = [:]
        var seen: Set<String> = []
        for (index, segment) in segments.enumerated() {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            let mark = marked[index]
            guard !text.isEmpty, seen.insert(lower).inserted || mark != nil else { continue }
            let name = segment.speaker.map { SpeakerStyle.name(for: $0, in: names) }
            let item = Item(index: index, time: segment.start, speaker: name, text: text)
            let negated = ["하지 않", "하지 않기", "안 하기로", "취소", "보류", "아직 미정", "not decided",
                           "haven't decided", "didn't agree", "not going to", "don't need to"].contains(where: lower.contains)
            if mark == .decision || (mark == nil && !negated && !text.hasSuffix("?")
                                      && Self.decision.contains(where: lower.contains)) {
                decisions.append(item)
            }
            if mark == .action || (mark == nil && !negated && Self.action.contains(where: lower.contains)) {
                actions.append(item)
            }
            items.append(item)
            let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
                .filter { $0.count >= 2 && !Self.stop.contains($0) })
            terms.append(words)
            for word in words { counts[word, default: 0] += 1 }
        }

        // Pick representative quotes from successive sections, weighted by repeated topic words.
        let highValue = Set((decisions + actions).map(\.index)).union(marked.keys)
        let sections = min(5, max(1, Int(ceil(sqrt(Double(items.count))))))
        var best: [Int: (item: Item, score: Double)] = [:]
        for (i, item) in items.enumerated() {
            let topic = terms[i].reduce(0.0) { $0 + log(Double(counts[$1, default: 1])) }
            let length = min(1.0, Double(item.text.count) / 28)
            let score = length + topic / Double(max(1, terms[i].count)) + (highValue.contains(item.index) ? 1 : 0)
            let section = i * sections / items.count
            if score > (best[section]?.score ?? -1) { best[section] = (item, score) }
        }
        summary = best.keys.sorted().compactMap { best[$0]?.item }
        self.decisions = decisions
        self.actions = actions
    }

    var markdown: String {
        func group(_ title: String, _ items: [Item], checkboxes: Bool = false) -> String {
            guard !items.isEmpty else { return "" }
            return "## \(title)\n\n" + items.map {
                "- " + (checkboxes ? "[ ] " : "") + "\($0.text)  (\($0.source))"
            }.joined(separator: "\n") + "\n\n"
        }
        return group(String(localized: "Summary"), summary)
            + group(String(localized: "Decisions"), decisions)
            + group(String(localized: "Action items"), actions, checkboxes: true)
    }
}
