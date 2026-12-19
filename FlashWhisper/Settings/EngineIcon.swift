//
//  EngineIcon.swift
//  FlashWhisper
//

import SwiftUI

/// The logo of the company behind a speech model's engine: Cohere's for the
/// Cohere models, OpenAI's for Whisper. An engine without one gets a chip.
struct EngineIcon: View {
    /// `TranscriptionEngine.id` of the engine, as in `SpeechModel.engineID`.
    let engineID: String
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let logo {
                Image(logo)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "cpu")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.12)
            }
        }
        .frame(width: size, height: size)
        // Colors the OpenAI mark, which is a template; Cohere's keeps its own.
        .foregroundStyle(.primary.opacity(0.85))
        .accessibilityHidden(true)
    }

    private var logo: ImageResource? {
        switch engineID {
        case CohereEngine.engineID: .cohereLogo
        case WhisperKitEngine.engineID: .chatGPTLogo
        default: nil
        }
    }
}

#Preview {
    HStack(spacing: 16) {
        EngineIcon(engineID: CohereEngine.engineID)
        EngineIcon(engineID: WhisperKitEngine.engineID)
        EngineIcon(engineID: "preview")
    }
    .padding()
}
