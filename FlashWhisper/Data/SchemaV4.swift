//
//  SchemaV4.swift
//  FlashWhisper
//

import Foundation
import SwiftData

/// Dictations can be renamed and paused during transcription, just like imports.
nonisolated enum SchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)

    typealias ImportedFile = SchemaV3.ImportedFile
    typealias Meeting = SchemaV3.Meeting
    typealias VocabularyWord = SchemaV3.VocabularyWord

    static var models: [any PersistentModel.Type] {
        [Dictation.self, ImportedFile.self, Meeting.self, VocabularyWord.self]
    }

    @Model
    final class Dictation {
        /// The text in history. Changes here never type into the original app.
        var text: String = ""
        var transcriptionModelName: String?
        /// Resuming with a different model can add more names.
        var additionalModelNames: [String]?
        var customTitle: String?
        var transcriptionSeconds: TimeInterval = 0
        var pausedAt: TimeInterval?
        var pausedLanguage: String?
        var createdAt: Date = Date.now
        var duration: TimeInterval = 0
        var appName: String = ""
        var appBundleID: String = ""
        var audioFileName: String = ""
        var waveformData: Data?

        /// Older dictations have no timing information.
        var segmentsData: Data?
        var speakerNamesData: Data?
        @Transient private var segmentsCache = DecodedCache<[Transcript.Segment]>()

        var segments: [Transcript.Segment] {
            get {
                guard let segmentsData else { return [] }
                return segmentsCache.value(for: segmentsData) {
                    (try? JSONDecoder().decode([Transcript.Segment].self, from: $0)) ?? []
                }
            }
            set {
                segmentsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
            }
        }

        var speakerNames: [Int: String] {
            get {
                guard let speakerNamesData else { return [:] }
                return (try? JSONDecoder().decode([Int: String].self, from: speakerNamesData)) ?? [:]
            }
            set {
                speakerNamesData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
            }
        }

        init(
            text: String,
            transcriptionModelName: String? = nil,
            createdAt: Date = .now,
            duration: TimeInterval = 0,
            appName: String = "",
            appBundleID: String = "",
            audioFileName: String = "",
            waveformData: Data? = nil,
            segments: [Transcript.Segment] = []
        ) {
            self.text = text
            self.transcriptionModelName = transcriptionModelName
            self.createdAt = createdAt
            self.duration = duration
            self.appName = appName
            self.appBundleID = appBundleID
            self.audioFileName = audioFileName
            self.waveformData = waveformData
            self.segments = segments
        }
    }
}
