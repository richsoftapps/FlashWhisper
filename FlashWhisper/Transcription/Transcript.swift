//
//  Transcript.swift
//  FlashWhisper
//

import Foundation

/// Audio handed to a `Transcriber`.
nonisolated enum AudioSource: Sendable {
    /// An audio file in any format AVFoundation can read.
    case file(URL)
    /// Mono PCM samples in the range -1...1.
    case samples([Float], sampleRate: Double)
}

nonisolated struct TranscriptionOptions: Sendable {
    /// BCP-47 code of the spoken language, or `nil` to let the model detect it.
    var language: String?
    /// Whether a model that does not know `language` detects it instead of
    /// failing, for a language that was not chosen with this model in mind.
    var detectsUnsupportedLanguage = false
    /// An app-specific override for engines which offer both modes.
    var cleanSpeech: Bool?
}

/// Where a running transcription has got to.
nonisolated struct TranscriptionUpdate: Sendable, Equatable {
    /// Share of the audio transcribed so far, from 0 to 1.
    var fraction: Double
    /// The transcript so far. Its last part may still change.
    var text: String
    /// The timed segments that are finished and will not change. A
    /// transcription stopped at this point keeps these, and can carry on
    /// later from where `fraction` has got to.
    var segments: [Transcript.Segment] = []
}

nonisolated struct Transcript: Sendable, Equatable {
    nonisolated struct Segment: Sendable, Equatable, Codable {
        var text: String
        /// Seconds from the start of the audio.
        var start: TimeInterval
        var end: TimeInterval
        /// Who says this, numbered from 0 in the order the speakers first
        /// talk, or `nil` if speakers have not been told apart.
        var speaker: Int?
    }

    var text: String
    var segments: [Segment] = []
    /// BCP-47 code of the language the model heard, when it reports one.
    var language: String?
}

nonisolated enum TranscriptionError: LocalizedError {
    case noModelSelected
    case unknownModel(id: String)
    case unknownEngine(id: String)
    case modelNotInstalled(name: String)
    case unsupportedLanguage(language: String, modelName: String)
    case languageRequired(modelName: String)

    var errorDescription: String? {
        switch self {
        case .noModelSelected:
            String(localized: "No transcription model is selected.")
        case .unknownModel(let id):
            String(localized: "The model “\(id)” is no longer available.")
        case .unknownEngine(let id):
            String(localized: "The transcription engine “\(id)” is not available.")
        case .modelNotInstalled(let name):
            String(localized: "The model “\(name)” has not been downloaded.")
        case .unsupportedLanguage(let language, let modelName):
            String(localized: "The model “\(modelName)” does not support the language “\(language)”.")
        case .languageRequired(let modelName):
            String(localized: "The model “\(modelName)” cannot detect the language. Choose a language first.")
        }
    }
}
