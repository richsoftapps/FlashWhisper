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

    func index(in segments: [Transcript.Segment]) -> Int? {
        segments.lastIndex { $0.start <= time } ?? segments.indices.first
    }
}

extension SavedTranscript {
    var bookmarks: [TranscriptBookmark] {
        get {
            guard let bookmarksData else { return [] }
            return (try? JSONDecoder().decode([TranscriptBookmark].self, from: bookmarksData)) ?? []
        }
        set {
            bookmarksData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue.sorted { $0.time < $1.time })
        }
    }

    func mark(at time: TimeInterval, as kind: TranscriptBookmark.Kind = .bookmark) {
        var marks = bookmarks
        if let index = marks.firstIndex(where: { abs($0.time - time) < 0.1 }) {
            marks[index].kind = kind
        } else {
            marks.append(TranscriptBookmark(time: time, kind: kind))
        }
        bookmarks = marks
    }
}
