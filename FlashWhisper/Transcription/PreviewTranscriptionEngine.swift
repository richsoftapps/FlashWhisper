//
//  PreviewTranscriptionEngine.swift
//  FlashWhisper
//

#if DEBUG
import Foundation

/// A stand-in engine for previews and tests. Downloads take a moment and write
/// nothing to disk; transcription returns fixed text.
actor PreviewTranscriptionEngine: TranscriptionEngine {
    nonisolated let id = "preview"
    nonisolated let displayName = "Preview"
    nonisolated let models: [SpeechModel] = [
        SpeechModel(id: "preview/small", engineID: "preview", name: "Small",
                    summary: "Fastest, English only", downloadSize: 150_000_000, languages: ["en"]),
        SpeechModel(id: "preview/large", engineID: "preview", name: "Large",
                    summary: "Most accurate, multilingual", downloadSize: 1_500_000_000, languages: []),
    ]

    private var installed: Set<SpeechModel.ID>

    init(installed: Set<SpeechModel.ID> = []) {
        self.installed = installed
    }

    func isInstalled(_ model: SpeechModel) -> Bool {
        installed.contains(model.id)
    }

    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        for step in 1...10 {
            try await Task.sleep(for: .milliseconds(150))
            onProgress(Double(step) / 10)
        }
        installed.insert(model.id)
    }

    func delete(_ model: SpeechModel) {
        installed.remove(model.id)
    }

    func loadTranscriber(for model: SpeechModel) -> any Transcriber {
        PreviewTranscriber(model: model)
    }
}

private nonisolated struct PreviewTranscriber: Transcriber {
    let model: SpeechModel

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        let text = "This is a sample transcript from the \(model.name) model."
        onProgress(TranscriptionUpdate(fraction: 1, text: text))
        return Transcript(text: text, segments: [.init(text: text, start: 0, end: 3)], language: options.language ?? "en")
    }

    func unload() async {}
}
#endif
