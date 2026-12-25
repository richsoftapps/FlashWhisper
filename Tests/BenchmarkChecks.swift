import Foundation
import SwiftData
@testable import FlashWhisper

extension FlashWhisperChecks {
    static func benchmarkChecks(in temp: URL) async throws {
        documentChecks()
        try correctionChecks()
        findAndReplaceChecks()
        reviewChecks()
        meetingStatementChecks()
        try reopenReviews(in: temp)
        try await meetingRetryChecks(in: temp)
        try await compareChecks(in: temp)
    }

    private static func documentChecks() {
        let first = "안건을 확인했습니다.", budget = "예산은 이천만 원입니다."
        let file = Dictation(text: "\(first) \(budget)", segments: [
            .init(text: first, start: 0, end: 2, speaker: 0)
        ])
        file.speakerNames = [0: "민지"]
        file.replaceSegment(at: 0, with: "안건을 검토했습니다.")
        check(file.text == "안건을 검토했습니다. \(budget)", "edit preserves partial timing")
        check(file.textWithSpeakers.contains(budget) && file.textWithSpeakers.contains("민지"), "copy mixed text")
        for format in [TranscriptExport.markdown, .text] {
            check(ExportDocument(file, format: format)?.contents.contains(budget) == true, "mixed export \(format)")
        }
        for format in [TranscriptExport.subtitles, .webVTT] {
            let output = ExportDocument(file, format: format)!
            check(!output.contents.contains(budget) && output.omittedSentences == 1, "no fabricated \(format) timing")
        }
        let partial = TranscriptSearch(segments: file.segments, query: "이천만", speaker: nil, body: file.text)
        check(partial.matches.count == 1 && String(partial.highlighted(row: partial.matches[0], current: 0).characters) == budget, "untimed content indexed")
        let lines: [Transcript.Segment] = [
            .init(text: "다음 주에", start: 0, end: 1, speaker: 0),
            .init(text: "배포합니다.", start: 1, end: 2, speaker: 1)
        ]
        let hit = TranscriptSearch(segments: lines, query: "주에 배포", speaker: nil, body: "다음 주에 배포합니다.")
        check(hit.matches == [0] && hit.fragments[0]?.first?.hit == 0 && hit.fragments[1]?.first?.hit == 0, "cross-cue highlight")
        check(TranscriptSearch(segments: lines, query: "주에 배포", speaker: 0).matches.isEmpty, "speaker boundary")
        let gap = Dictation(text: "다음 주에 \(budget) \(budget) 배포합니다.", segments: lines)
        gap.mergeSegmentWithPrevious(at: 1)
        check(gap.segments == lines && gap.document.omittedSentences == 2, "cannot swallow an untimed passage")
        let name = Dictation(text: "FlashWhisper", segments: [.init(text: "FlashWhisper", start: 0, end: 1)])
        name.replaceSegment(at: 0, with: "Flash\nWhisper")
        check(TranscriptExport.plainText(of: name) == "FlashWhisper", "preserve intra-word split in TXT")
        name.mergeSegmentWithPrevious(at: 1)
        check(name.segments.first?.text == name.text && name.segments.count == 1, "exact merge separator")
        let spelling = Dictation(text: "안녕 하세요. 다음 문장.", segments: [
            .init(text: "안녕하세요.", start: 0, end: 1)
        ])
        check(spelling.document.displaySegment(at: 0).text == "안녕 하세요.", "display uses searchable spacing")
        spelling.replaceSegment(at: 0, with: "안녕하세요.")
        check(spelling.text == "안녕하세요. 다음 문장.", "explicitly restore cue spelling")
        spelling.replaceSegment(at: 0, with: "반갑습니다.")
        check(spelling.text == "반갑습니다. 다음 문장.", "body and cue spacing can differ")
        let repeated = Dictation(text: "네. 추가 문장. 네.", segments: [
            .init(text: "네.", start: 0, end: 1), .init(text: "네.", start: 3, end: 4)
        ])
        repeated.replaceSegment(at: 1, with: "아니요.")
        check(repeated.text == "네. 추가 문장. 아니요.", "replace only the chosen occurrence")
    }

    private static func correctionChecks() throws {
        let original = "이 Notion 발표. 이 Notion 보류. 이 Notion 확인."
        let segments: [Transcript.Segment] = [
            .init(text: "이", start: 0, end: 0.4, speaker: 1),
            .init(text: "Notion 발표.", start: 0.4, end: 1, speaker: 1),
            .init(text: "이 Notion 보류.", start: 1, end: 2, speaker: 1)
        ]
        let file = Dictation(text: original, segments: segments)
        let history = CorrectionHistory()
        let plan = TranscriptCorrection(document: file.document, term: "이 Notion", replacement: "이노션")
        check(plan.matches.count == 3 && plan.matches.allSatisfy(\.allowed), "correction preview includes untimed tail")
        history.apply(plan, excluding: [1], to: file)
        check(file.transcript == "이노션 발표. 이 Notion 보류. 이노션 확인.", "exclude one occurrence")
        check(file.segments.count == 2 && file.segments.first == .init(text: "이노션 발표.", start: 0, end: 1, speaker: 1)
              && file.segments.last == segments.last, "only touched adjacent cues combined")
        check(history.suggestion?.term == "이 Notion", "suggest after two approved corrections")
        history.undo(file)
        check(file.text == original && file.segments == segments && history.suggestion == nil, "undo restores timing and text")
        history.apply(plan, excluding: [0, 2], to: file)
        check(history.suggestion == nil && file.segments.last?.text == "이노션 보류.", "one approved occurrence is insufficient")
        let one = file.text
        history.apply(plan, excluding: [], to: file)
        check(file.text == one, "ignore stale preview")
        file.segments[0].speaker = 0
        history.undo(file)
        check(file.segments[0].speaker == 0 && file.text == one, "undo cannot overwrite newer edits")
        let protected = TranscriptCorrection(document: file.document, term: "이 Notion", replacement: "이노션")
        check(protected.matches.count == 2 && !protected.matches[0].allowed, "no cross-speaker replacements")
        let twins = Dictation(text: "이 노션 회의. 이 노션 광고.", segments: [
            .init(text: "이 노션 회의.", start: 0, end: 1), .init(text: "이 노션 광고.", start: 1, end: 2)
        ])
        let edits = CorrectionHistory()
        edits.edit(twins, index: 0, text: "이노션 회의.")
        check(edits.suggestion == nil, "no vocabulary after one inline edit")
        edits.edit(twins, index: 1, text: "이노션 광고.")
        let container = try ModelContainer.inMemory()
        let context = container.mainContext
        let words = FetchDescriptor<VocabularyWord>()
        check(edits.suggestion?.term == "이 노션" && (try? context.fetchCount(words)) == 0, "inline suggestion is opt-in")
        if let pair = edits.suggestion {
            edits.addToVocabulary(pair, in: context)
            edits.addToVocabulary(pair, in: context)
        }
        check(try context.fetchCount(words) == 1, "duplicate vocabulary prevented")
        check(context.vocabularyReplacer().apply(to: "이 노션 회의") == "이노션 회의", "accepted rule works")
        let other = try ModelContainer.inMemory()
        let example = Dictation(text: "이 Notion 캠페인. 이 Notion 발표.")
        other.mainContext.insert(example)
        other.mainContext.insert(VocabularyWord(term: "노션", replacement: "Notion"))
        let proposal = CorrectionHistory()
        proposal.apply(TranscriptCorrection(document: example.document, term: "이 Notion", replacement: "이노션"),
                       excluding: [], to: example)
        check(proposal.suggestion?.term == "이 노션", "offer the pre-dictionary name, not the output of another rule")
        if let pair = proposal.suggestion { proposal.addToVocabulary(pair, in: other.mainContext) }
        check(other.mainContext.vocabularyReplacer().apply(to: "노션에서 이 노션 캠페인") == "Notion에서 이노션 캠페인",
              "accepted name outranks the shorter vocabulary rule")
        let same = Dictation(text: "a a a", segments: [.init(text: "a a a", start: 0, end: 1)])
        let replace = TranscriptCorrection(document: same.document, term: "a", replacement: "aa")
        let changed = replace.result(excluding: [1])
        check(changed.text == "aa a aa" && changed.segments[0].text == changed.text, "replacement never reprocesses output")
    }

    private static func findAndReplaceChecks() {
        let original = "노션 노션. 노션 회의. 노션 메모. 노션 종료."
        let file = Dictation(text: original, segments: [
            .init(text: "노션 노션.", start: 0, end: 2, speaker: 0),
            .init(text: "노션 회의.", start: 2, end: 4, speaker: 1),
            .init(text: "노션 종료.", start: 6, end: 8, speaker: 0)
        ])
        let find = TranscriptFind()
        let history = CorrectionHistory()
        let manager = UndoManager()
        manager.groupsByEvent = false
        func search() -> TranscriptSearch {
            TranscriptSearch(document: file.document, query: find.query, speaker: find.speaker)
        }
        find.query = "노션"
        find.replacement = "Notion"
        check(search().hits.count == 5, "count every occurrence, including the untimed passage")
        find.speaker = 0
        let filtered = search()
        check(filtered.matches == [0, 0, 2], "scope and repeated occurrences match the rendered rows")
        find.move(-1, in: filtered)
        check(find.current(in: filtered)?.row == 2, "previous wraps across the speaker's turns")
        find.move(1, in: filtered)
        find.move(1, in: filtered)
        check(find.current(in: filtered)?.id == 1 && filtered.fragments[0]?.count == 2, "second hit in one row")
        let highlighted = filtered.highlighted(row: 0, current: 1)
        check(String(highlighted.characters) == "노션 노션." && highlighted.runs.count == 4, "highlight all occurrences")
        manager.beginUndoGrouping()
        find.replaceCurrent(in: filtered, recording: file, history: history, undoManager: manager)
        manager.endUndoGrouping()
        check(file.transcript == "노션 Notion. 노션 회의. 노션 메모. 노션 종료.", "only the current occurrence changes")
        check(find.current(in: search())?.row == 2, "advance past the replaced occurrence")
        check(manager.canUndo, "transcript replacement registers native undo")
        manager.undo()
        check(file.transcript == original && manager.canRedo, "native undo restores the original")
        manager.redo()
        check(file.segments[0].text == "노션 Notion.", "native redo restores only the selected match")
        history.undo(file, undoManager: manager)
        check(file.transcript == original && !history.canUndo(file), "Undo button and keyboard use the same history")
        let bulk = TranscriptCorrection(search: search(), replacement: find.replacement)
        check(bulk.matches.count == 3 && bulk.speaker == 0, "review contains only the selected speaker")
        manager.beginUndoGrouping()
        history.apply(bulk, excluding: [1], to: file, undoManager: manager)
        manager.endUndoGrouping()
        check(file.transcript == "Notion 노션. 노션 회의. 노션 메모. Notion 종료.", "preserve excluded, untimed and other speakers")
        manager.undo()
        check(file.transcript == original && file.segments.last?.text == "노션 종료.", "one undo covers the whole batch")
        find.expanded = true
        find.close()
        check(!find.handlesEscape && find.speaker == 0 && find.replacement.isEmpty, "close find preserves independent filter")
        check(find.isVisible, "the find bar stays while only one speaker is listed")
        find.speaker = nil
        check(!find.isVisible, "the find bar goes with the last filter")
        find.show("  ")
        check(!find.isVisible, "a page opened without a search has no find bar")
        find.show("노션")
        check(find.isVisible && find.focusRequests == 0, "a search from a list shows the find bar without taking the cursor")
        find.close()
        find.open(replacing: true)
        check(find.isVisible && find.expanded && find.focusRequests == 1, "Find and Replace opens both fields")

        let repeated = Dictation(text: "a a a")
        let plain = TranscriptFind()
        plain.query = "a"
        plain.replacement = "aa"
        let before = TranscriptSearch(document: repeated.document, query: plain.query, speaker: nil)
        plain.replaceCurrent(in: before, recording: repeated, history: CorrectionHistory(), undoManager: nil)
        check(repeated.text == "aa a a" && plain.position == 2, "skip new matches inside the replacement")
        let spans = Dictation(text: "one two", segments: [
            .init(text: "one", start: 0, end: 1, speaker: 0), .init(text: "two", start: 1, end: 2, speaker: 1)
        ])
        plain.query = "one two"
        plain.replacement = "three"
        let mixed = TranscriptSearch(document: spans.document, query: plain.query, speaker: nil)
        plain.replaceCurrent(in: mixed, recording: spans, history: CorrectionHistory(), undoManager: nil)
        check(spans.text == "one two" && mixed.hits.first?.allowed == false, "single replace preserves speaker boundary")
        check(TranscriptCorrection(document: spans.document, term: plain.query, replacement: "x", speaker: 0).matches.isEmpty,
              "speaker filter never selects a partial match crossing into another speaker")
    }

    private static func reviewChecks() {
        // The 24 benchmark sentences followed by a separate set of unseen variants.
        let cases: [(String, String)] = [
            ("D", "출시일은 다음 주 화요일로 확정했습니다."),
            ("D", "이번에는 서울에서 만나기로 했습니다."),
            ("D", "두 번째 디자인으로 최종 결정했습니다."),
            ("D", "추가 예산은 이미 승인됐습니다."),
            ("D", "최종 가격은 월 구천 원으로 정했습니다."),
            ("D", "회의 녹음은 기기에만 저장하는 것으로 합의했습니다."),
            ("D", "기존 결제 방식을 그대로 유지하기로 했습니다."),
            ("D", "최종안은 파란색입니다."),
            ("A", "제가 내일까지 견적서를 보내겠습니다."),
            ("A", "민지 씨는 금요일까지 회의록을 공유해 주세요."),
            ("A", "오류 기록은 제가 확인할게요."),
            ("A", "수요일 오전에 고객에게 다시 연락해야 합니다."),
            ("A", "지훈 씨가 내일 수정본을 올리기로 했습니다."),
            ("A", "다음 주까지 예산안을 정리해 주시겠어요?"),
            ("A", "저는 오늘 안에 초안을 전달하겠습니다."),
            ("A", "디자인 팀은 다음 회의 전에 시안을 준비해 주십시오."),
            ("N", "출시일은 아직 결정하지 못했습니다."),
            ("N", "다음 주에 배포하기로 한 건 아닙니다."),
            ("N", "최종 가격을 확정했나요?"),
            ("N", "그럼 오늘 회의는 여기서 마치겠습니다."),
            ("N", "제가 공유할 자료는 없습니다."),
            ("N", "회의실에서는 잠시만 기다려 주세요."),
            ("N", "노션에서 이노션 캠페인 자료를 읽었습니다."),
            ("N", "플래시 위스퍼는 녹음과 전사를 지원합니다."),
            ("D", "색상은 초록색으로 정했어요."),
            ("D", "다음 모임은 온라인으로 진행하기로 하였습니다."),
            ("A", "기획팀이 화요일까지 일정을 작성하기로 했습니다."),
            ("A", "계약서 사본을 전달해 주실 수 있을까요?"),
            ("A", "다음 달에 견적을 다시 확인할게요."),
            ("N", "서명을 하기로 한 것은 아닙니다."),
            ("N", "견적이 승인됐나요"),
            ("N", "공유할 문서가 없어요."),
            ("N", "잠깐만 마이크를 꺼 주세요."),
            ("N", "요금은 아직 확정되지 않았습니다."),
            ("N", "회의를 마치겠습니다."),
            ("A", "민수는 금요일까지 원고를 전달하기로 했습니다."),
            ("A", "제가 내일 회의용 마이크를 주문하겠습니다."),
            ("N", "지금 마이크를 켜 주세요.")
        ]
        let lines: [Transcript.Segment] = cases.enumerated().map { i, item in
            .init(text: item.1, start: Double(i), end: Double(i + 1))
        }
        for stamped in [false, true] {
            let marks = stamped ? lines.map { TranscriptBookmark(time: $0.start) } : []
            let notes = MeetingNotes(segments: lines, names: [:], marks: marks)
            check(notes.decisions.map(\.index) == cases.indices.filter { cases[$0].0 == "D" }, "decisions \(stamped)")
            check(notes.actions.map(\.index) == cases.indices.filter { cases[$0].0 == "A" }, "actions \(stamped)")
        }
        let turns: [Transcript.Segment] = [
            .init(text: "공유하겠습니다.", start: 0, end: 2, speaker: 0),
            .init(text: "공유하겠습니다.", start: 2, end: 4, speaker: 1)
        ]
        let file = Dictation(text: "공유하겠습니다. 공유하겠습니다.", segments: turns)
        func notes() -> MeetingNotes {
            MeetingNotes(segments: file.segments, names: [0: "A", 1: "B"], marks: file.bookmarks, reviews: file.noteReviews)
        }
        check(notes().actions.compactMap(\.speaker) == ["A", "B"], "same obligation, different speakers")
        file.mark(at: 0, as: .decision)
        file.mark(at: 0)
        file.mark(at: 1)
        check(notes().decisions.map(\.index) == [0] && notes().actions.map(\.index) == [1], "typed marks win")
        let first = notes().decisions[0].reviewKey!, second = notes().actions[0].reviewKey!
        file.review(first, text: "배포 확정")
        file.review(second, text: nil)
        file.mark(at: 3)
        let reviewed = notes()
        check(reviewed.decisions.first?.confirmed == true && reviewed.decisions.first?.quote == turns[0].text,
              "confirmed edit retains source")
        check(reviewed.actions.isEmpty && reviewed.excluded.count == 1 && !reviewed.markdown.contains("- [ ]")
              && reviewed.markdown.contains("배포 확정"), "excluded task and edited decision in Markdown")
        check(file.bookmarks.count == 3 && file.segments == turns, "notes do not change marks or transcript")
        file.noteReviews.removeAll { $0.key == second }
        check(notes().actions.count == 1, "restore suggestion")
        file.replaceSegment(at: 0, with: "다른 발언입니다.")
        check(notes().decisions.first?.confirmed == false, "changed quote invalidates previous review")
        check(notes().confirmed.isEmpty && notes().markers[0] == [.init(kind: .decision, confirmed: false)],
              "a changed source keeps its bookmark but loses the old confirmation")
    }

    private static func meetingStatementChecks() {
        for text in ["Decided: we ship on Thursday.", "Agreed: no release on Friday.", "We're going with the blue one.",
                     "그럼 목요일에 배포하는 걸로 하죠.", "결론: 목요일에 배포합니다.", "다음 주에 만나기로 해요."] {
            check(MeetingNoteClassifier.classify(text) == .decision, "decision: \(text)")
        }
        for text in ["I can do that tomorrow morning.", "Sure, I can test the upgrade.", "Let me check with the team.",
                     "Ann will write the release notes.", "Next step: book the room.", "I'm going to send the draft."] {
            check(MeetingNoteClassifier.classify(text) == .action, "action: \(text)")
        }
        for text in ["I can see your screen.", "Let me share my screen?", "It will take an hour.", "I can't do that.",
                     "The build passed last night, so we can ship on Thursday.", "Who tests the upgrade?",
                     "I agreed with most of it.", "Action movies are fun."] {
            check(MeetingNoteClassifier.classify(text) == nil, "neither: \(text)")
        }
        func classify(_ text: String, marks: [TranscriptBookmark] = [], reviews: [MeetingReview] = []) -> MeetingNotes {
            MeetingNotes(segments: [.init(text: text, start: 0, end: 20, speaker: 1)], names: [1: "Alex"],
                         marks: marks, reviews: reviews, transcript: text)
        }
        let decision = "다음 달 출시로 확정했습니다."
        let task = "제가 오늘 견적서를 보내겠습니다."
        let text = "\(decision) \(task)"
        let auto = classify(text)
        check(auto.decisions.map(\.text) == [decision] && auto.actions.map(\.text) == [task], "both kinds in one cue")
        check(auto.markers.isEmpty && auto.confirmed.isEmpty, "suggestions alone do not label transcript rows")
        let accepted = classify(text, reviews: [.init(key: auto.actions[0].reviewKey!, text: "견적서 발송")])
        check(accepted.confirmed.map(\.text) == ["견적서 발송"]
              && accepted.markers[0] == [.init(kind: .action, confirmed: true)],
              "confirmed automatic action is visible without a bookmark")
        let mixed = classify("결제 방식은 아직 미정입니다. 제가 내일까지 자료를 공유하겠습니다.")
        check(mixed.decisions.isEmpty && mixed.actions.map(\.text) == ["제가 내일까지 자료를 공유하겠습니다."],
              "negation confined to its own statement")
        let questions = classify("확정했나요? 다음 회의는 수요일로 정했습니다. 회의록 작성해 주시겠어요?")
        check(questions.decisions.count == 1 && questions.actions.count == 1, "status question and task request")
        let conversational = classify("A안으로 가죠. 일정은 제가 정리해서 내일까지 드릴게요.")
        check(conversational.decisions.count == 1 && conversational.actions.count == 1, "Korean spoken commitments")
        let shorthand = classify("민지가 금요일까지 견적서를 보낸다.")
        check(shorthand.actions.count == 1, "deadline and owner in meeting minutes")
        let english = classify("Decision: we will use blue. Action item: Casey to send slides by Friday.")
        check(english.decisions.map(\.text) == ["Decision: we will use blue."] && english.actions.count == 1,
              "explicit English labels have priority")
        let agreement = classify("We agreed to ship version 1.5 on Friday. I'll email the group.")
        check(agreement.decisions.first?.text == "We agreed to ship version 1.5 on Friday." && agreement.actions.count == 1,
              "multiple English statements and decimal")
        let punct = classify("출시일은 내일로 확정했습니다 제가 오늘 견적서를 보내겠습니다")
        check(punct.decisions.count == 1 && punct.actions.count == 1, "speech without final punctuation")

        let clauses = classify("출시일은 금요일로 결정했고 제가 공지를 올릴게요.")
        check(clauses.decisions.count == 1 && clauses.actions.count == 1, "a decision and a task joined by a connective")
        check(classify("민수는 어제까지 정리를 완료했습니다.").actions.isEmpty, "completed work is not a future task")
        let split: [Transcript.Segment] = [
            .init(text: "다음 주에 출시하기로", start: 1, end: 2, speaker: 0),
            .init(text: "했습니다.", start: 2, end: 3, speaker: 0),
            .init(text: "예산안을", start: 4, end: 5, speaker: 0),
            .init(text: "공유하겠습니다.", start: 5, end: 7, speaker: 0)
        ]
        let joined = MeetingNotes(segments: split, names: [:], marks: [], transcript: split.map(\.text).joined(separator: " "))
        check(joined.decisions.first?.index == 0 && joined.decisions.first?.text == "다음 주에 출시하기로 했습니다.",
              "split decision keeps the start of the sentence")
        check(joined.actions.map(\.text) == ["예산안을 공유하겠습니다."], "split action includes the object")
        var other = split
        other[1].speaker = 1
        other[3].start = 6.5
        let apart = MeetingNotes(segments: other, names: [:], marks: [])
        check(apart.decisions.isEmpty && apart.actions.map(\.text) == ["공유하겠습니다."],
              "never combine separate speakers or long pauses")

        let marks: [TranscriptBookmark] = [
            .init(time: 1, kind: .decision, note: "금요일 배포"),
            .init(time: 6, kind: .action, note: "민지 씨가 확인"),
            .init(time: 10, kind: .action, note: "업체에 공유")
        ]
        let manual = classify("두 가지입니다.", marks: marks)
        check(manual.decisions.map(\.text) == ["금요일 배포"] && manual.actions.map(\.text) == ["민지 씨가 확인", "업체에 공유"],
              "retain multiple typed marks, including two tasks on the same cue")
        check(manual.actions.map(\.time) == [6, 10] && manual.actions.first?.quote == "두 가지입니다." &&
              manual.markdown.contains("0:06") && manual.markdown.contains("업체에 공유"), "mark text and exact offset")
        let edited = classify("두 가지입니다.", marks: marks, reviews: [.init(key: manual.actions[0].reviewKey!, text: nil)])
        check(edited.actions.map(\.text) == ["업체에 공유"] && edited.excluded.count == 1,
              "exclude only one of two marked tasks")
        let file = Dictation(text: text, segments: [.init(text: text, start: 0, end: 10)])
        file.mark(at: 0, as: .decision)
        file.mark(at: 0, as: .action)
        file.mark(at: 0, as: .decision)
        file.mark(at: 0)
        let both = classify(text, marks: file.bookmarks)
        check(file.bookmarks.count == 2 && both.actions.map(\.quote) == [task] && both.decisions.map(\.quote) == [decision],
              "both types on a single timestamp with no duplicate")
        let acceptedMark = classify(text, marks: file.bookmarks, reviews: [.init(key: both.actions[0].reviewKey!, text: task)])
        check(acceptedMark.markers[0] == [.init(kind: .action, confirmed: true), .init(kind: .decision, confirmed: false)],
              "confirm only one type of mark in a shared row")
        let hidden = classify(text, marks: file.bookmarks, reviews: [.init(key: both.actions[0].reviewKey!, text: nil)])
        check(hidden.confirmed.isEmpty && hidden.markers[0] == [.init(kind: .decision, confirmed: false)],
              "excluded marks stay out of the inline labels and confirmed filter")
        let repeated = classify("\(task) \(task)")
        check(Set(repeated.actions.map(\.id)).count == 2, "stable separate identities for repeated tasks")
        let kept = classify("\(task) \(task)", reviews: [.init(key: repeated.actions[1].reviewKey!, text: "보내기")])
        check(kept.actions.map(\.text) == [task, "보내기"], "edit the second repeated task only")
        let missing = MeetingNotes(segments: [.init(text: decision, start: 0, end: 3)], names: [:], marks: [], transcript: text)
        check(missing.actions.first?.time == nil && missing.actions.first?.text == task && missing.actions[0].index < 0,
              "untimed notes have no fabricated timestamp")
        let untimed = MeetingNotes(segments: [], names: [:], marks: [], transcript: text)
        check(untimed.decisions.count == 1 && untimed.actions.count == 1, "plain transcripts support notes")
        let orphan = MeetingNotes(segments: [], names: [:], marks: marks)
        check(orphan.actions.map(\.text) == ["민지 씨가 확인", "업체에 공유"], "typed notes without speech remain available")
        check(orphan.markers.isEmpty, "a bookmark with no corresponding speech cannot label an untimed row")
        let reviewedText = MeetingNotes(segments: [], names: [:], marks: [],
            reviews: [.init(key: untimed.actions[0].reviewKey!, text: task)], transcript: text)
        check(reviewedText.markers[-1] == [.init(kind: .action, confirmed: true)], "confirmed label on untimed text")
        let removed = classify(task, reviews: [.init(key: classify(task).actions[0].reviewKey!, text: nil)])
        check(!removed.markdown.contains(task), "excluded task stays out of the copied summary")
    }

    private static func reopenReviews(in folder: URL) throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let config = ModelConfiguration(schema: schema, url: folder.appendingPathComponent("review.store"),
                                        cloudKitDatabase: .none)
        do {
            let store = try ModelContainer(for: schema, configurations: config)
            let file = Dictation(text: "발표하겠습니다.", segments: [.init(text: "발표하겠습니다.", start: 0, end: 1)])
            store.mainContext.insert(file)
            let mark = TranscriptBookmark(time: 0, kind: .action, note: "발표 담당")
            file.bookmarksData = try JSONEncoder().encode([mark])
            let notes = MeetingNotes(segments: file.segments, names: [:], marks: file.bookmarks)
            file.review(notes.actions[0].reviewKey!, text: "신제품 발표")
            try store.mainContext.save()
        }
        let reopened = try ModelContainer(for: schema, configurations: config)
        let saved = try reopened.mainContext.fetch(FetchDescriptor<Dictation>())[0]
        let notes = MeetingNotes(segments: saved.segments, names: [:], marks: saved.bookmarks, reviews: saved.noteReviews)
        check(notes.actions.first?.text == "신제품 발표" && saved.bookmarks.first?.note == "발표 담당",
              "legacy bookmarks and new review data survive reopening")
    }

    private static func meetingRetryChecks(in folder: URL) async throws {
        let fm = FileManager.default
        let context = try ModelContainer.inMemory()
        let fake = EmptyFixture()
        let models = SpeechModelManager(engines: [fake])
        await models.refresh()
        models.selectedModelID = fake.model.id
        let importer = FileImportController(speechModels: models, speakers: .init(), modelContainer: context)
        defer { importer.watcher.stop() }
        for (i, discard) in [false, true, true].enumerated() {
            let name = "meeting-\(i)"
            let disposable = folder.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: disposable, withIntermediateDirectories: true)
            let audio = disposable.appendingPathComponent("sample.wav")
            try makeWAV(audio)
            let id = importer.enqueueMeeting(audio: audio, title: name, speaking: Data(), discardAudio: discard)
            for _ in 0..<300 {
                if importer.job(withID: id) == nil { break }
                try await Task.sleep(for: .milliseconds(15))
            }
            let files = try context.mainContext.fetch(FetchDescriptor<ImportedFile>())
            guard let file = files.first(where: { $0.title == name }) else {
                check(false, "missing meeting \(String(describing: importer.job(withID: id)?.state))")
                return
            }
            check(!fm.fileExists(atPath: disposable.path) && (file.existingAudioURL == nil) == discard, "meeting cleanup \(i)")
            check(file.transcript == (i == 2 ? "Recovered" : ""), "meeting retry outcome \(i)")
            check(await fake.calls == [1, 3, 5][i], "only one retry for opted-in empty results \(i)")
            check(importer.emptyMeetingWarnings == (i == 0 ? [] : ["meeting-1"]), "warn only on final failure \(i)")
        }
        var count = 0
        let recovered = try await FileImportController.transcribeWithRetry(ifEmpty: true, language: "ko") { language in
            count += 1
            if count == 1 { return Transcript(text: " ") }
            check(language == nil, "retry detects language")
            throw CocoaError(.fileReadUnknown)
        }
        check(count == 2 && recovered.text.isEmpty, "retry error follows empty-result policy")
        count = 0
        let cues = try await FileImportController.transcribeWithRetry(ifEmpty: true, language: nil) { _ in
            count += 1
            return Transcript(text: "", segments: [.init(text: "spoken", start: 0, end: 1)])
        }
        check(count == 1 && cues.text == "spoken", "timed speech is not silence")
    }

    private static func compareChecks(in folder: URL) async throws {
        let context = try ModelContainer.inMemory()
        let slow = EmptyFixture()
        await slow.hold()
        let manager = SpeechModelManager(engines: [slow, PreviewTranscriptionEngine(installed: ["preview/small", "preview/large"])])
        await manager.refresh()
        manager.selectedModelID = "preview/small"
        let importer = FileImportController(speechModels: manager, speakers: .init(), modelContainer: context)
        defer { importer.watcher.stop() }
        let audio = folder.appendingPathComponent("compare.wav")
        try makeWAV(audio)
        let stored = try await ImportedAudioStore.store(audio)
        let original = ImportedFile(title: "Edited", duration: 2, transcript: "Edited.", audioFileName: stored,
                                    segments: [.init(text: "Edited.", start: 0, end: 2, speaker: 0)])
        original.speakerNames = [0: "Alex"]
        original.mark(at: 0.2, as: .action)
        context.mainContext.insert(original)
        try context.mainContext.save()
        importer.retranscribe(original, language: nil, modelID: slow.model.id)
        let running = importer.job(for: original)!
        for _ in 0..<300 {
            if running.live != nil { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        check(running.live != nil, "cancel while pinned inference is running")
        importer.remove(running.id)
        check(manager.selectedModelID == "preview/small" && original.transcript == "Edited." &&
              original.speakerNames[0] == "Alex" && original.existingAudioURL != nil, "cancel leaves original intact")
        for adopt in [false, true] {
            importer.retranscribe(original, language: nil, modelID: "preview/large")
            let job = importer.job(for: original)!
            for _ in 0..<300 {
                if case .review = job.state { break }
                try await Task.sleep(for: .milliseconds(15))
            }
            guard case .review(let candidate) = job.state else {
                check(false, "missing review \(job.state)")
                return
            }
            check(candidate.text.contains("Large") && candidate.models == ["Large"] && manager.selectedModelID == "preview/small",
                  "pinned model without changing global selection")
            check(original.transcript == "Edited." && original.speakerNames[0] == "Alex", "unchanged until adopted")
            if adopt { try importer.adopt(job) } else { importer.remove(job.id) }
            check(original.transcript == (adopt ? candidate.text : "Edited.") && importer.job(for: original) == nil,
                  "explicit comparison choice")
            check(original.speakerNames[0] == "Alex" && original.segments.first?.speaker == 0 &&
                  original.bookmarks.first?.kind == .action, "names and bookmarks survive comparison")
        }
        // One without text has nothing to compare the new transcript to.
        let empty = ImportedFile(title: "Empty", duration: 2, audioFileName: try await ImportedAudioStore.store(audio))
        context.mainContext.insert(empty)
        try context.mainContext.save()
        importer.retranscribe(empty, language: nil, modelID: "preview/large")
        for _ in 0..<300 {
            guard let job = importer.job(for: empty) else { break }
            if case .review = job.state { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        check(importer.job(for: empty) == nil && empty.transcript.contains("Large") &&
              empty.transcriptionModelNames == ["Large"], "a first transcript is used without a comparison")
        let ordinary = try await manager.transcribe(.samples([], sampleRate: 16_000))
        check(ordinary.text.contains("Small"), "ordinary work still uses the default model")
    }
}

private actor EmptyFixture: TranscriptionEngine, Transcriber {
    nonisolated let id = "empty"
    nonisolated let displayName = "Empty"
    nonisolated let model = SpeechModel(id: "empty/one", engineID: "empty", name: "Empty",
                                        summary: "", downloadSize: 0, languages: [])
    nonisolated var models: [SpeechModel] { [model] }
    var calls = 0
    var waiting = false
    func hold() { waiting = true }
    func isInstalled(_ model: SpeechModel) -> Bool { true }
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) {}
    func delete(_ model: SpeechModel) {}
    func loadTranscriber(for model: SpeechModel) -> any Transcriber { self }
    func unload() {}
    func transcribe(_ audio: AudioSource, options: TranscriptionOptions,
                    onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void) async throws -> Transcript {
        guard case .samples(let samples, _) = audio, !samples.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if waiting {
            onProgress(.init(fraction: 0.1, text: "Working"))
            try await Task.sleep(for: .seconds(15))
        }
        calls += 1
        return Transcript(text: calls == 5 ? "Recovered" : "  ")
    }
}

