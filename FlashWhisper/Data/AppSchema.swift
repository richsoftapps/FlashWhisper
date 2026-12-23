//
//  AppSchema.swift
//  FlashWhisper
//

import SwiftData

// The rest of the app uses these names, so moving to a new schema version only
// means repointing the aliases.
typealias CurrentSchema = SchemaV5
typealias Dictation = CurrentSchema.Dictation
typealias ImportedFile = CurrentSchema.ImportedFile
typealias Meeting = CurrentSchema.Meeting
typealias VocabularyWord = CurrentSchema.VocabularyWord

/// Every schema version the app has shipped, oldest first, and how to move
/// between them.
nonisolated enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self, SchemaV5.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
            .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
            .lightweight(fromVersion: SchemaV3.self, toVersion: SchemaV4.self),
            .lightweight(fromVersion: SchemaV4.self, toVersion: SchemaV5.self),
        ]
    }
}
