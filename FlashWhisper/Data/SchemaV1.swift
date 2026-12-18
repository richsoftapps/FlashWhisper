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
/// Remembers the decoded form of a model's JSON property until the JSON
/// changes. A class, so that filling it from a getter does not count as a
/// change to the model.
nonisolated final class DecodedCache<Value>: @unchecked Sendable {
    private var entry: (data: Data, value: Value)?

    func value(for data: Data, decode: (Data) -> Value) -> Value {
        if let entry, entry.data == data { return entry.value }
        let value = decode(data)
        entry = (data, value)
        return value
    }
}

nonisolated enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Dictation.self, ImportedFile.self, Meeting.self, VocabularyWord.self]
    }

    /// One dictation. `text` is empty when no speech was found in the recording.
    @Model
    final class Dictation {
        var text: String = ""
        var createdAt: Date = Date.now
        /// Length of the recording, in seconds.
        var duration: TimeInterval = 0
        /// Name of the app the text was dictated into, as shown to the user.
        var appName: String = ""
        /// Bundle identifier of that app, used to look up its icon.
        var appBundleID: String = ""
        /// Name of the kept recording inside `DictationAudioStore.directory`.
        /// Empty for a dictation made before recordings were kept.
        var audioFileName: String = ""
        /// The recording's loudness over time, one byte per bar of the
        /// waveform, as made by `DictationAudioStore.waveform(of:)`.
        var waveformData: Data?

        init(
            text: String,
            createdAt: Date = .now,
            duration: TimeInterval = 0,
            appName: String = "",
            appBundleID: String = "",
            audioFileName: String = "",
            waveformData: Data? = nil
        ) {
            self.text = text
            self.createdAt = createdAt
            self.duration = duration
            self.appName = appName
            self.appBundleID = appBundleID
            self.audioFileName = audioFileName
            self.waveformData = waveformData
        }
    }

    /// A recorded meeting and its transcript.
    @Model
    final class ImportedFile {
        /// The id of the import job that produced this, so a screen following
        /// the job can carry on showing the result.
        ///
        /// Optional because a row saved before this property existed has no
        /// value for it: a store migration fills in literal defaults such as
        /// `""` and `0`, but not `UUID()`. Read `stableID` instead.
        var importID: UUID?
        /// The file's name without its extension.
        var title: String = ""
        var importedAt: Date = Date.now
        /// Length of the audio, in seconds.
        var duration: TimeInterval = 0
        var transcript: String = ""
        /// Name of the kept audio inside `ImportedAudioStore.directory`: the
        /// audio extracted from a video, or a copy of an audio file.
        var audioFileName: String = ""
        /// How long the model took to transcribe the audio, in seconds, or 0
        /// if unknown.
        var transcriptionSeconds: TimeInterval = 0
        /// How many seconds of the audio are transcribed, if transcription was
        /// paused before the end: the transcript covers the audio up to here,
        /// and resuming carries on from here. `nil` for a finished transcript.
        var pausedAt: TimeInterval?
        /// The language the paused transcription was told to expect, so that
        /// resuming uses the same one. `nil` if the model detected it.
        var pausedLanguage: String?
        /// The transcript's timed segments, as JSON of `[Transcript.Segment]`.
        /// `nil` for a row saved before segments were kept. Read and write
        /// `segments` instead.
        var segmentsData: Data?

        /// The transcript in timed parts, or empty if none were kept.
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

        /// Screens read `segments` on every redraw, and a long file has
        /// thousands of them, so the decoded form is kept. Not stored.
        @Transient private var segmentsCache = DecodedCache<[Transcript.Segment]>()

        /// Names the user gave to speakers, as JSON of `[Int: String]` keyed by
        /// `Transcript.Segment.speaker`. Read and write `speakerNames` instead.
        var speakerNamesData: Data?

        /// Names the user gave to speakers. A speaker without one is shown as
        /// "Speaker 1", "Speaker 2"…
        var speakerNames: [Int: String] {
            get {
                guard let speakerNamesData else { return [:] }
                return (try? JSONDecoder().decode([Int: String].self, from: speakerNamesData)) ?? [:]
            }
            set {
                speakerNamesData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
            }
        }

        /// `importID`, giving the row one first if it has none.
        var stableID: UUID {
            if let importID { return importID }
            let id = UUID()
            importID = id
            return id
        }

        init(
            importID: UUID = UUID(),
            title: String,
            importedAt: Date = .now,
            duration: TimeInterval = 0,
            transcript: String = "",
            audioFileName: String = "",
            transcriptionSeconds: TimeInterval = 0,
            segments: [Transcript.Segment] = []
        ) {
            self.importID = importID
            self.title = title
            self.importedAt = importedAt
            self.duration = duration
            self.transcript = transcript
            self.audioFileName = audioFileName
            self.transcriptionSeconds = transcriptionSeconds
            self.segmentsData = segments.isEmpty ? nil : try? JSONEncoder().encode(segments)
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
        /// Text that replaces `term` in transcripts. Empty for a plain word,
        /// which is only a spelling hint for the model.
        var replacement: String = ""
        var createdAt: Date = Date.now

        init(term: String, replacement: String = "", createdAt: Date = .now) {
            self.term = term
            self.replacement = replacement
            self.createdAt = createdAt
        }
    }
}
