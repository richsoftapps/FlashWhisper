//
//  SchemaV2.swift
//  FlashWhisper
//

import Foundation
import SwiftData

/// Records the model names alongside each transcript. Older records have no model information.
nonisolated enum SchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)

    typealias Meeting = SchemaV1.Meeting
    typealias VocabularyWord = SchemaV1.VocabularyWord

    static var models: [any PersistentModel.Type] {
        [Dictation.self, ImportedFile.self, Meeting.self, VocabularyWord.self]
    }

    /// One dictation. `text` is empty when no speech was found in the recording.
    @Model
    final class Dictation {
        var text: String = ""
        var transcriptionModelName: String?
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
            transcriptionModelName: String? = nil,
            createdAt: Date = .now,
            duration: TimeInterval = 0,
            appName: String = "",
            appBundleID: String = "",
            audioFileName: String = "",
            waveformData: Data? = nil
        ) {
            self.text = text
            self.transcriptionModelName = transcriptionModelName
            self.createdAt = createdAt
            self.duration = duration
            self.appName = appName
            self.appBundleID = appBundleID
            self.audioFileName = audioFileName
            self.waveformData = waveformData
        }
    }

    /// An imported file and its transcript.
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
        /// Resuming a paused file can use a different model for the remaining audio.
        var transcriptionModelNames: [String]?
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
}
