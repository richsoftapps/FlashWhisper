//
//  TranscriptionModelLabel.swift
//  FlashWhisper
//

import SwiftUI

/// The models saved with a transcript, independent of the current selection:
/// each one's logo and name. Shows nothing if none was recorded.
struct TranscriptionModelLabel: View {
    let names: [String]

    @Environment(SpeechModelManager.self) private var models

    var body: some View {
        if !names.isEmpty {
            HStack(spacing: 10) {
                ForEach(names, id: \.self) { name in
                    HStack(spacing: 5) {
                        EngineIcon(engineID: engineID(of: name), size: 14)
                        Text(verbatim: name)
                    }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Transcribed with \(names.formatted(.list(type: .and)))"))
        }
    }

    /// Only the name is saved. A model that has since been renamed or removed
    /// is matched by the company in its name.
    private func engineID(of name: String) -> String {
        if let model = models.models.first(where: { $0.name == name }) { return model.engineID }
        if name.localizedCaseInsensitiveContains("Cohere") { return CohereEngine.engineID }
        if name.localizedCaseInsensitiveContains("Parakeet") { return ParakeetEngine.engineID }
        if name.localizedCaseInsensitiveContains("Haas") { return HaasEngine.engineID }
        if name.localizedCaseInsensitiveContains("GigaAM") { return GigaAMEngine.engineID }
        if name.localizedCaseInsensitiveContains("Whisper") { return WhisperKitEngine.engineID }
        return ""
    }
}
