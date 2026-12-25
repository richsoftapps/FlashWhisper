import Foundation

/// Speech engines cut audio at time or silence boundaries. A single cue can
/// contain several different statements, questions and instructions.
nonisolated enum MeetingNoteClassifier {
    typealias Kind = TranscriptBookmark.Kind

    // Keep the original punctuation and avoid splitting decimal numbers, e.g. 1.5.
    private static let boundary = try! NSRegularExpression(
        pattern: [
            #"(?<=[.!?。！？;；])\s+|\n+|(?<=[。！？])(?=\S)|(?<=[가-힣]\.)(?=[가-힣])"#,
            #"(?<=습니다|할게요|했어요|합니다|주세요|드릴게요|결정했고|확정했고|합의했고|정했고|승인됐고)\s+(?=\S)"#,
            #"\s+(?=(?:결정\s*사항|액션\s*아이템|할\s*일|decision|action\s*item)\s*[:：])"#,
            #"(?<=,)\s+(?=(?:and\s+)?(?:i['’]ll|i\s+will|please|we\s+agreed|제가|저는)\s)"#,
            #"\s+(?=and\s+(?:i['’]ll|i\s+will|please|we\s+agreed)\s)"#
        ].joined(separator: "|"),
        options: .caseInsensitive
    )

    static func statements(in text: String) -> [String] {
        var result: [String] = []
        var start = text.startIndex
        func append(_ end: String.Index) {
            let part = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { result.append(part) }
        }
        for match in boundary.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            append(range.lowerBound)
            start = range.upperBound
        }
        append(text.endIndex)
        return result
    }

    /// Only attach a short unfinished phrase to an immediately adjacent cue.
    /// Avoid borrowing context from a completed sentence or another speaker.
    static func continues(_ left: String, with right: String) -> Bool {
        let prefix = left.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !prefix.isEmpty, prefix.count < 180,
              !prefix.contains(/[.?!。！？;；]/) else { return false }
        let suffix = right.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if prefix.contains(/(?:하기로|기로|확정|결정|합의|승인|하겠|보내겠|했|해\s*주)$/),
           suffix.contains(/^(?:하|했|합|되|됐|습니|겠|세요|십시오|시겠)/) { return true }
        if prefix.contains(/(?:까지|안을|서를|에게|를|으로|로|내일|오늘|해|드릴)$/),
           classify(suffix) != nil { return true }
        return prefix.contains(/(?:\bi['’]ll|\bi will|\bwe agreed to|\bwe decided to|\bplease)$/)
    }

    private static let negative = [
        "하지않", "하지못", "안하기로", "한건아", "한것은아", "한게아", "한바없", "아닙", "아니에요",
        "없습니다", "없어요", "안됐", "안했", "않기로", "못했", "않았습니다", "취소", "보류", "미정", "미확정",
        "아직논의", "검토중", "확정전", "결정전", "할필요없", "안해도", "미결정", "아직결정안"
    ]
    private static let temporary = [
        "기다려", "잠시만", "잠깐만", "음소거", "마이크를꺼", "마이크를켜", "화면이보", "회의를마치",
        "회의는여기서", "화면을공유해주", "소리가들리", "손을들어주", "회의를종료", "쉬었다",
        "양해부탁", "박수", "잘부탁"
    ]
    private static let decisions = [
        "결정했", "결정합", "결정됐", "결정되었", "기로정", "기로결정", "기로합의", "확정했", "확정합", "확정됐",
        "합의했", "진행하죠", "승인했", "승인됐", "승인되었", "채택했", "정했습니다", "정했어요",
        "확정되었", "최종안은", "최종안으로", "결정입니다", "결론은", "확정입니다", "결정되었습니다",
        "로가죠", "로갑시다", "로합시다", "로하죠", "로정하죠", "로통일합시다", "로진행하겠습니다",
        "걸로하죠", "걸로하시죠", "걸로합시다", "걸로하겠습니다", "걸로정", "걸로결정",
        "로확정", "로결정", "로정하겠습니다", "로채택", "최종승인"
    ]
    private static let actions = [
        "까지해", "하겠습니다", "할게요", "할께요", "해드릴게요", "부탁드", "부탁해", "해야합니다",
        "해야해", "해야돼", "하기바랍니다", "주세요", "주십시오", "보낼게", "보내겠습니다", "드리겠습니다",
        "담당은", "다음할일", "드릴게", "보내드리", "올릴게", "맡을게", "볼게요", "줄게요", "해야겠",
        "해야된다", "해야한다", "해야할것같", "해주시기", "할예정입니다"
    ]
    private static let work = [
        "보내", "보낸", "공유", "전달", "올리", "올린", "검토", "작성", "준비", "확인", "연락", "제출", "정리",
        "수정", "배포", "담당", "보고", "회신", "예약", "구매", "업로드", "발송", "수집", "마무리"
    ]

    nonisolated(unsafe) private static let offer = try! Regex(
        #"(?:^(?:(?:ok|okay|yes|yeah|sure|and|so)[,.]?\s+)?(?:i\s+can|let\s+me|i['’]m\s+going\s+to|i\s+am\s+going\s+to)|\bwill)\s+"#
            + #"(?:do\s+(?:that|this|it)|take\s+(?:that|this|it|care)|handle|send|write|draft|review|test|fix|prepare|schedule|"#
            + #"book|finish|share|update|follow\s+up|look\s+into|check\s+with|set\s+up|reach\s+out)\b"#
    )

    static func classify(_ source: String) -> Kind? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let compact = text.filter { !$0.isWhitespace }
        guard !negative.contains(where: compact.contains), !temporary.contains(where: compact.contains),
              !["not decided", "haven't decided", "didn't agree", "not going to", "don't need to", "not to ",
                "will not ", "won't ", "share my screen", "please wait", "one moment", "not approved", "no decision", "no action item",
                "not yet", "haven't agreed", "do not need", "we didn't decide"].contains(where: text.contains)
        else { return nil }

        let request = ["주시겠", "줄래", "주실래", "주실수있", "부탁드려도될", "해줄수있", "해주실수"]
            .contains(where: compact.contains) || ["can you ", "could you ", "would you "].contains(where: text.hasPrefix)
        if request { return .action }
        guard !text.contains("?"), !text.contains("？"),
              !["했나요", "됐나요", "했습니까", "할까요", "하실래요", "인가요", "하시나요", "했을까요",
                "했는지", "됐습니까", "할건가요", "결정하면", "확정되면"].contains(where: compact.contains)
        else { return nil }

        // An explicit spoken heading has priority over verbs in the statement.
        if text.contains(/^(?:decision|decided|agreed|resolved|conclusion|결론|결정\s*사항|결정)\s*[:：-]\s*\S/) { return .decision }
        if text.contains(/^(?:action\s*item|action|next\s*step|todo|to-do|할\s*일|액션\s*아이템)\s*[:：-]\s*\S/) { return .action }

        let commitment = ["기로했", "기로하였", "기로정했", "기로한다", "기로하자", "기로합시다", "기로해요", "기로하죠", "기로합니다", "기로하겠"]
            .contains(where: compact.contains)
        let deadline = compact.contains("까지")
        if deadline && !commitment && compact.contains(/(?:했습니다|했어요|보냈습니다|마쳤습니다|완료됐습니다)[.!]?$/) {
            return decisions.contains(where: compact.contains) ? .decision : nil
        }
        if commitment || deadline {
            // A topic particle on its own ("모임은", "일정은") is not an assignee.
            let explicitOwner = text.contains(/(?:제가|저는|[가-힣]+(?:\s*씨|\s*님|\s*팀|담당자)(?:은|는|이|가))\s/)
            let namedSubject = text.contains(/(?:^|\s)[가-힣]{2,4}(?:이|가)\s/)
            let namedWithDeadline = deadline && text.contains(/(?:^|\s)[가-힣]{2,4}(?:은|는)\s/)
            let hasTask = work.contains(where: compact.contains) || (explicitOwner && compact.contains("진행"))
            if (explicitOwner || namedSubject || namedWithDeadline) && hasTask { return .action }
            if commitment { return .decision }
        }
        if decisions.contains(where: compact.contains)
            || ["we decided", "we agreed", "we approved", "the decision is", "decided to", "let's go with",
                "settled on", "approved the", "we have decided", "we've agreed", "we’ve agreed", "we’ve decided", "it's decided",
                "it’s decided", "final decision is", "we're going with", "we’re going with", "we are going with",
                "we'll go with", "we’ll go with", "we will go with", "let’s go with", "agreed to", "we've decided", "we have agreed"].contains(where: text.contains) {
            return .decision
        }
        if actions.contains(where: compact.contains)
            || ["i'll ", "i’ll ", "i will ", "we will ", "we'll ", "we’ll ", "please ", "can you ", "could you ",
                "need to ", "needs to ", "action item", "follow up with", "will send", "will share", "will review",
                "will prepare", "will follow up", "will deliver", "will update"].contains(where: text.contains) {
            return .action
        }
        // "I can do that tomorrow", "Let me check with them", "Ann will write the notes".
        if text.contains(Self.offer) { return .action }
        return nil
    }
}
