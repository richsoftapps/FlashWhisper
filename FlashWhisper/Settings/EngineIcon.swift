//
//  EngineIcon.swift
//  FlashWhisper
//

import SwiftUI

/// The logo of the company behind a speech model's engine: Cohere's for the
/// Cohere models, OpenAI's for Whisper, NVIDIA's for Parakeet, Third
/// Intelligence's for Haas, GigaChat's for GigaAM, which its team makes. An
/// engine without one gets a chip.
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
        // Colors the OpenAI and GigaChat marks, which are templates; the others
        // keep their own.
        .foregroundStyle(.primary.opacity(0.85))
        .accessibilityHidden(true)
    }

    private var logo: ImageResource? { Self.logo(of: engineID) }

    fileprivate static func logo(of engineID: String) -> ImageResource? {
        switch engineID {
        case CohereEngine.engineID: .cohereLogo
        case WhisperKitEngine.engineID: .chatGPTLogo
        case ParakeetEngine.engineID: .nvidiaLogo
        case HaasEngine.engineID: .haasLogo
        case GigaAMEngine.engineID: .gigaChatLogo
        default: nil
        }
    }
}

/// A speech model as an item of a menu: its engine's logo and its name.
struct ModelMenuLabel: View {
    let model: SpeechModel

    var body: some View {
        Label {
            Text(verbatim: model.name)
        } icon: {
            icon
        }
        // Menus may leave icons out otherwise.
        .labelStyle(.titleAndIcon)
    }

    private var icon: Image {
        guard let logo = EngineIcon.logo(of: model.engineID),
              // A menu draws an image at the image's own size, whatever frame
              // the view has, so the size is set on a copy of the image.
              let image = NSImage(resource: logo).copy() as? NSImage
        else { return Image(systemName: "cpu") }
        image.size = NSSize(width: 16, height: 16)
        return Image(nsImage: image)
    }
}

#Preview {
    HStack(spacing: 16) {
        EngineIcon(engineID: CohereEngine.engineID)
        EngineIcon(engineID: WhisperKitEngine.engineID)
        EngineIcon(engineID: ParakeetEngine.engineID)
        EngineIcon(engineID: HaasEngine.engineID)
        EngineIcon(engineID: GigaAMEngine.engineID)
        EngineIcon(engineID: "preview")
    }
    .padding()
}
