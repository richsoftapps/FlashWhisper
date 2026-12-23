import Foundation
import SwiftData

/// Optional additions keep older recordings and dictionary entries readable.
nonisolated enum SchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    typealias Meeting = SchemaV4.Meeting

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
        var bookmarksData: Data?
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

    @Model
    final class ImportedFile {
        var discardAudioAfterProcessing: Bool = false
        /// The opted-in source of a paused import. Cleared on completion.
        var pendingWatchID: UUID?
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
        var bookmarksData: Data?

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

    @Model
    final class VocabularyWord {
        var matchesInsideWords: Bool = false
        var term: String = ""
        /// Text that replaces `term` in transcripts. Empty for a plain
        /// word from an earlier version, which no longer does anything.
        var replacement: String = ""
        var createdAt: Date = Date.now

        init(term: String, replacement: String = "", createdAt: Date = .now) {
            self.term = term
            self.replacement = replacement
            self.createdAt = createdAt
        }
    }
}
