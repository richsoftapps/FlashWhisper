//
//  SchemaV1.swift
//  FlashWhisper
//

import Foundation
import SwiftData

/// First shipped version of the store. Once released, never edit these models
/// in place: copy them into a `SchemaV2`, change them there, and add a stage to
/// `AppMigrationPlan`.
///
/// Every stored property has a default value and there are no unique
/// constraints, so the schema stays compatible with CloudKit sync.
nonisolated enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Dictation.self, Meeting.self, VocabularyWord.self]
    }

    /// One piece of dictated text.
    @Model
    final class Dictation {
        var text: String = ""
        var createdAt: Date = Date.now
        /// Length of the recording, in seconds.
        var duration: TimeInterval = 0

        init(text: String, createdAt: Date = .now, duration: TimeInterval = 0) {
            self.text = text
            self.createdAt = createdAt
            self.duration = duration
        }
    }

    /// A recorded meeting and its transcript.
    @Model
    final class Meeting {
        var title: String = ""
        var startedAt: Date = Date.now
        /// Length of the recording, in seconds.
        var duration: TimeInterval = 0
        var transcript: String = ""

        init(title: String, startedAt: Date = .now, duration: TimeInterval = 0, transcript: String = "") {
            self.title = title
            self.startedAt = startedAt
            self.duration = duration
            self.transcript = transcript
        }
    }

    /// A word or name the transcriber should spell exactly this way.
    @Model
    final class VocabularyWord {
        var term: String = ""
        var createdAt: Date = Date.now

        init(term: String, createdAt: Date = .now) {
            self.term = term
            self.createdAt = createdAt
        }
    }
}
