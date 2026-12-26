import Foundation

/// Audio offsets survive edits, splits, speaker renumbering and retranscription.
nonisolated struct TranscriptBookmark: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable {
        case bookmark, decision, action

        var title: String {
            switch self {
            case .bookmark: String(localized: "Bookmark")
            case .decision: String(localized: "Decision")
            case .action: String(localized: "Action item")
            }
        }

        var symbol: String {
            switch self {
            case .bookmark: "bookmark.fill"
            case .decision: "checkmark.seal"
            case .action: "checklist"
            }
        }
    }

    var id = UUID()
    var time: TimeInterval
    var kind: Kind = .bookmark
    var note = ""

    /// Whether the user wrote something, and did not only mark the moment.
    var hasNote: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func index(in segments: [Transcript.Segment]) -> Int? {
        segments.lastIndex { $0.start <= time } ?? segments.indices.first
    }
}

/// Read existing bookmark arrays, including those saved during recording.
/// Keep writing the original format on recordings with no reviewed suggestions.
private nonisolated struct TranscriptAnnotations: Codable {
    var bookmarks: [TranscriptBookmark] = []
    var reviews: [MeetingReview] = []
}

extension SavedTranscript {
    private var annotations: TranscriptAnnotations {
        get {
            guard let bookmarksData else { return .init() }
            let decoder = JSONDecoder()
            if let data = try? decoder.decode(TranscriptAnnotations.self, from: bookmarksData) { return data }
            return .init(bookmarks: (try? decoder.decode([TranscriptBookmark].self, from: bookmarksData)) ?? [])
        }
        set {
            if newValue.reviews.isEmpty && newValue.bookmarks.isEmpty {
                bookmarksData = nil
            } else if let data = try? (newValue.reviews.isEmpty
                ? JSONEncoder().encode(newValue.bookmarks) : JSONEncoder().encode(newValue)) {
                bookmarksData = data
            }
        }
    }

    var bookmarks: [TranscriptBookmark] {
        get { annotations.bookmarks }
        set { annotations.bookmarks = newValue.sorted { $0.time < $1.time } }
    }

    /// Whether something the user wrote about it contains `term`.
    func hasNote(containing term: String) -> Bool {
        bookmarksData != nil && bookmarks.contains { $0.note.localizedCaseInsensitiveContains(term) }
    }

    var noteReviews: [MeetingReview] {
        get { annotations.reviews }
        set { annotations.reviews = newValue }
    }

    func review(_ key: MeetingReview.Key, text: String?) {
        var reviews = noteReviews.filter { $0.key != key }
        reviews.append(MeetingReview(key: key, text: text))
        noteReviews = reviews
    }

    func mark(at time: TimeInterval, as kind: TranscriptBookmark.Kind = .bookmark) {
        var marks = bookmarks
        let nearby = marks.indices.filter { abs(marks[$0].time - time) < 0.001 }
        if let same = nearby.first(where: { marks[$0].kind == kind }) {
            let id = marks[same].id
            noteReviews.removeAll { $0.key.bookmarkID == id && $0.text == nil }
            return
        }
        if kind == .bookmark, !nearby.isEmpty { return }
        if let plain = nearby.first(where: { marks[$0].kind == .bookmark }) {
            marks[plain].kind = kind
        } else {
            // A turn can carry both a decision and an action. Changing an
            // existing bookmark's type is a separate operation in Bookmarks.
            marks.append(TranscriptBookmark(time: time, kind: kind))
        }
        bookmarks = marks
    }
}
