//
//  ParakeetEngine.swift
//  FlashWhisper
//

import FluidAudio
import Foundation

/// NVIDIA Parakeet running on Core ML through FluidAudio.
///
/// Parakeet Ultra is Moondream's further training of Parakeet TDT 0.6B v3, in
/// FluidInference's conversion. It is licensed under CC BY 4.0, which asks for
/// the credit shown in Settings under Model Licenses.
nonisolated struct ParakeetEngine: TranscriptionEngine {
    static let engineID = "parakeet"

    let id = ParakeetEngine.engineID
    let displayName = "Parakeet"

    let models: [SpeechModel] = [
        SpeechModel(
            id: ParakeetEngine.ultraID,
            engineID: ParakeetEngine.engineID,
            name: "Parakeet Ultra",
            summary: String(localized: "25 European languages, fastest"),
            downloadSize: (ParakeetEngine.files + ParakeetEngine.spotterFiles).reduce(0) { $0 + $1.size },
            languages: ParakeetEngine.languages,
            staysLoaded: true,
            usesVocabulary: true
        ),
    ]

    private static let ultraID = "\(engineID)/ultra"

    /// The languages the model was trained on. FluidAudio's `Language` also
    /// has a few it was not.
    private static let languages: Set<String> = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it",
        "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk",
    ]

    /// Pinned to one revision, so that the files always have the sizes below.
    private static let baseURL = URL(
        string: "https://huggingface.co/FluidInference/parakeet-ultra-coreml/resolve/95eaa59a39d4394f047a4dc5cce480388a60d1b6/"
    )!

    /// Every file the model needs, as laid out below `baseURL`.
    private static let files: [ModelFileDownloader.File] = [
        .init(path: "Decoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Decoder.mlmodelc/coremldata.bin", size: 560),
        .init(path: "Decoder.mlmodelc/model.mil", size: 13_110),
        .init(path: "Decoder.mlmodelc/weights/weight.bin", size: 23_604_992),
        .init(path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Encoder.mlmodelc/coremldata.bin", size: 514),
        .init(path: "Encoder.mlmodelc/model.mil", size: 1_002_653),
        .init(path: "Encoder.mlmodelc/weights/weight.bin", size: 594_211_328),
        .init(path: "JointDecisionv3.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "JointDecisionv3.mlmodelc/coremldata.bin", size: 592),
        .init(path: "JointDecisionv3.mlmodelc/model.mil", size: 11_777),
        .init(path: "JointDecisionv3.mlmodelc/weights/weight.bin", size: 12_642_764),
        .init(path: "Preprocessor.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Preprocessor.mlmodelc/coremldata.bin", size: 486),
        .init(path: "Preprocessor.mlmodelc/metadata.json", size: 2_841),
        .init(path: "Preprocessor.mlmodelc/model.mil", size: 28_181),
        .init(path: "Preprocessor.mlmodelc/weights/weight.bin", size: 491_072),
        .init(path: "parakeet_vocab.json", size: 151_122),
    ]

    /// A second, small model that listens for the user's vocabulary: NVIDIA's
    /// Parakeet CTC 110M, also in FluidInference's conversion. Parakeet takes
    /// no word list itself.
    private static let spotterURL = URL(
        string: "https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml/resolve/accdafd8cf8a2ff1cabe3c11e54416b405d409aa/"
    )!

    private static let spotterFiles: [ModelFileDownloader.File] = [
        .init(path: "AudioEncoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "AudioEncoder.mlmodelc/coremldata.bin", size: 505),
        .init(path: "AudioEncoder.mlmodelc/metadata.json", size: 3_456),
        .init(path: "AudioEncoder.mlmodelc/model.mil", size: 1_060_924),
        .init(path: "AudioEncoder.mlmodelc/weights/weight.bin", size: 100_778_304),
        .init(path: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "MelSpectrogram.mlmodelc/coremldata.bin", size: 330),
        .init(path: "MelSpectrogram.mlmodelc/metadata.json", size: 1_962),
        .init(path: "MelSpectrogram.mlmodelc/model.mil", size: 12_584),
        .init(path: "MelSpectrogram.mlmodelc/weights/weight.bin", size: 567_712),
        .init(path: "tokenizer.json", size: 360_106),
        .init(path: "vocab.json", size: 16_086),
    ]

    private static func spotterFolder(in folder: URL) -> URL {
        folder.appending(path: "vocabulary", directoryHint: .isDirectory)
    }

    /// A folder from before the vocabulary model was part of the download is
    /// not complete.
    func isInstalled(_ model: SpeechModel) async -> Bool {
        guard let folder = SpeechModelStorage.installedFolder(of: model) else { return false }
        let spotter = Self.spotterFolder(in: folder)
        return Self.spotterFiles.allSatisfy {
            FileManager.default.fileExists(atPath: spotter.appending(path: $0.path).path(percentEncoded: false))
        }
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard model.id == Self.ultraID else { throw TranscriptionError.unknownModel(id: model.id) }
        let directory = SpeechModelStorage.directory(for: model)
        let size = Double(Self.files.reduce(0) { $0 + $1.size })
        let share = size / Double(model.downloadSize)
        try await ModelFileDownloader.download(Self.files, from: Self.baseURL, to: directory) {
            onProgress($0 * share)
        }
        try await ModelFileDownloader.download(
            Self.spotterFiles, from: Self.spotterURL, to: Self.spotterFolder(in: directory)
        ) { onProgress($0 == 1 ? 1 : share + $0 * (1 - share)) }
        try Task.checkCancellation()
        try SpeechModelStorage.markInstalled(model, folder: directory)
    }

    func delete(_ model: SpeechModel) async throws {
        try SpeechModelStorage.remove(model)
    }

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard model.id == Self.ultraID else { throw TranscriptionError.unknownModel(id: model.id) }
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        // `loadLocal` never downloads anything by itself.
        let manager = AsrManager(models: try AsrModels.loadLocal(from: folder, version: .ultra))
        return ParakeetTranscriber(model: model, manager: manager, spotterFolder: Self.spotterFolder(in: folder))
    }

    /// Also loads the vocabulary model once, which is otherwise only loaded
    /// for the first transcription with a vocabulary.
    @concurrent
    func prepare(_ model: SpeechModel) async throws {
        try await loadTranscriber(for: model).unload()
        if let folder = SpeechModelStorage.installedFolder(of: model) {
            _ = try await CtcModels.loadDirect(from: Self.spotterFolder(in: folder))
        }
    }
}

private actor ParakeetTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var manager: AsrManager?

    /// Length of the pieces long audio is handed over in. FluidAudio splits
    /// each into the model's 15-second windows, which overlap, and joins them
    /// again; it only returns timed words once a whole piece is done. A
    /// minute takes well under a second, so progress still moves steadily,
    /// and a paused transcription can carry on from the last piece.
    private static let pieceSeconds = 60
    /// Whatever is left once it is no longer than this is one last piece.
    private static let lastPieceSeconds = 75
    /// The model refuses audio under 0.3 seconds; silence fills it up.
    private static let minimumSamples = Int(AudioSource.modelSampleRate)

    /// Where the vocabulary model is, and what is loaded of it.
    private let spotterFolder: URL
    private var spotter: CtcModels?
    /// Set up for one list of words, and kept until the list changes.
    private var boosting: (words: [String], session: VocabularyBoostingSession)?

    init(model: SpeechModel, manager: AsrManager, spotterFolder: URL) {
        self.model = model
        self.manager = manager
        self.spotterFolder = spotterFolder
    }

    /// Finds the user's words in the audio. `nil` if there are none, or if
    /// setting it up failed: the transcript is then only without them.
    private func boostingSession(for words: [String]) async -> VocabularyBoostingSession? {
        guard !words.isEmpty else { return nil }
        if let boosting, boosting.words == words { return boosting.session }
        do {
            let models: CtcModels
            if let spotter {
                models = spotter
            } else {
                models = try await CtcModels.loadDirect(from: spotterFolder)
                spotter = models
            }
            let session = try await VocabularyBoostingSession(
                vocabulary: CustomVocabularyContext(terms: words.map { CustomVocabularyTerm(text: $0) }),
                ctcModels: models,
                config: VocabularyRescorer.Config(spotterRescueEnabled: false),
                thresholds: .init(cbw: 2, minSimilarity: 0.6)
            )
            boosting = (words, session)
            return session
        } catch {
            return nil
        }
    }

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        guard let manager else { throw TranscriptionError.modelNotInstalled(name: model.name) }
        // Without a language the model works it out itself. Naming one only
        // keeps it from writing in another alphabet.
        let language = try options.language.map { code in
            guard model.supports(language: code), let language = Language(rawValue: code) else {
                throw TranscriptionError.unsupportedLanguage(language: code, modelName: model.name)
            }
            return language
        }
        let samples = try audio.modelSamples()
        // Loads the vocabulary model the first time. The first report comes
        // after that: the time a transcription takes counts from there.
        let boosting = await boostingSession(for: options.vocabulary)
        try Task.checkCancellation()
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        var text = ""
        var segments: [Transcript.Segment] = []
        let ranges = CohereAudio.chunks(
            of: samples, maximumSeconds: Self.pieceSeconds, searchSeconds: 10, lastSeconds: Self.lastPieceSeconds
        )
        for range in ranges {
            try Task.checkCancellation()
            if !CohereAudio.isSilent(samples[range]) {
                var piece = Array(samples[range])
                if piece.count < Self.minimumSamples {
                    piece += Array(repeating: 0, count: Self.minimumSamples - piece.count)
                }
                var state = try TdtDecoderState()
                let result = try await manager.transcribe(piece, decoderState: &state, language: language)
                var pieceText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let tokens = result.tokenTimings ?? []
                var words = Self.wordTimings(from: tokens)
                if let boosting,
                   boosting.hasCTCRescoringCandidates(text: pieceText, tokenTimings: tokens),
                   let found = await boosting.rescore(text: pieceText, tokenTimings: tokens, audioSamples: piece),
                   found.wasModified {
                    let replacements = found.replacements.filter { Self.wasUnsure(of: $0, in: tokens) }
                    if !replacements.isEmpty {
                        words = Self.replacing(replacements, in: words)
                        pieceText = words.map(\.word).joined(separator: " ")
                    }
                }
                if !pieceText.isEmpty {
                    let offset = Double(range.lowerBound) / AudioSource.modelSampleRate
                    let end = Double(range.upperBound) / AudioSource.modelSampleRate
                    let sentences = CohereAudio.sentences(
                        from: words.map {
                            CohereAudio.TimedWord(
                                text: $0.word, start: min($0.startTime + offset, end), end: min($0.endTime + offset, end)
                            )
                        },
                        joinWithoutSpaces: false
                    )
                    text += (text.isEmpty ? "" : " ") + pieceText
                    segments += sentences.isEmpty
                        ? [Transcript.Segment(text: pieceText, start: offset, end: end)]
                        : sentences
                }
            }
            onProgress(TranscriptionUpdate(
                fraction: Double(range.upperBound) / Double(max(samples.count, 1)), text: text, segments: segments
            ))
        }
        return Transcript(text: text, segments: segments, language: options.language)
    }

    /// The words with their times, each ending where its last letters do.
    ///
    /// The model gives a punctuation mark the pause that follows it, which
    /// can be several seconds, so its duration does not count.
    private static func wordTimings(from tokens: [TokenTiming]) -> [WordTiming] {
        buildWordTimings(from: tokens.map { token in
            let isPunctuation = !token.token.contains { $0.isLetter || $0.isNumber }
            guard isPunctuation else { return token }
            return TokenTiming(
                token: token.token, tokenId: token.tokenId, startTime: token.startTime, endTime: token.startTime,
                confidence: token.confidence
            )
        })
    }

    /// Whether Parakeet had doubts about the words a listed one would replace.
    ///
    /// The vocabulary model knows only English, and takes sure words of other
    /// languages for listed ones that look like them. Parakeet is hardly ever
    /// unsure of an ordinary word, and nearly always of a name it got wrong:
    /// 6 of 7 such names had a token at 0.88 or less, while 8 of 10 ordinary
    /// words wrongly replaced had nothing below 0.99.
    private static func wasUnsure(of result: VocabularyRescorer.RescoringResult, in tokens: [TokenTiming]) -> Bool {
        guard let range = result.tokenRange, range.upperBound <= tokens.count else { return false }
        return tokens[range].contains { token in
            token.confidence < 0.9 && token.token.contains { $0.isLetter || $0.isNumber }
        }
    }

    /// The words with the listed ones put in, which may each stand for
    /// several. The marks around the replaced words stay.
    private static func replacing(
        _ replacements: [VocabularyRescorer.RescoringResult], in words: [WordTiming]
    ) -> [WordTiming] {
        var words = words
        // From the end, so that the places of earlier ones stay right.
        let ordered = replacements.filter(\.shouldReplace)
            .compactMap { result in result.wordRange.flatMap { range in result.replacementWord.map { (range, $0) } } }
            .sorted { $0.0.lowerBound > $1.0.lowerBound }
        for (range, word) in ordered where !range.isEmpty && range.upperBound <= words.count {
            let isMark = { (character: Character) in !character.isLetter && !character.isNumber }
            let first = words[range.lowerBound], last = words[range.upperBound - 1]
            let before = first.word.prefix(while: isMark)
            let after = String(last.word.reversed().prefix(while: isMark).reversed())
            words.replaceSubrange(range, with: [WordTiming(
                word: before + word + (word.hasSuffix(after) ? "" : after),
                startTime: first.startTime, endTime: last.endTime
            )])
        }
        return words
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
        spotter = nil
        boosting = nil
    }
}
