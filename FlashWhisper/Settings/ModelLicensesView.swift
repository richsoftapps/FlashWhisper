//
//  ModelLicensesView.swift
//  FlashWhisper
//

import SwiftUI

/// Model credits and license links remain available even after a model is removed.
struct ModelLicensesView: View {
    var onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onBack) {
                Label("Models", systemImage: "chevron.left")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Models")
            .padding(.bottom, 4)

            Text("Transcription")
                .font(.headline)
            VStack(spacing: 0) {
                ModelLicenseRow(
                    logo: .chatGPTLogo, name: "Whisper Large V3 Turbo",
                    license: "[MIT](https://github.com/openai/whisper/blob/main/LICENSE)",
                    credit: "[Whisper](https://huggingface.co/openai/whisper-large-v3-turbo) © 2022 OpenAI. [Argmax](https://huggingface.co/argmaxinc/whisperkit-coreml) converted the model to Core ML for WhisperKit."
                )
                Divider().padding(.horizontal, 16)
                ModelLicenseRow(
                    logo: .cohereLogo, name: "Cohere Transcribe 2 Nano",
                    license: "[Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0)",
                    credit: "Rich Soft converted and quantized the encoder and decoder from [Cohere Labs](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) for Core ML. [FluidInference](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) provided the word alignment model, vocabulary, and tokenizer."
                )
                Divider().padding(.horizontal, 16)
                ModelLicenseRow(
                    logo: .cohereLogo, name: "Cohere Transcribe 2",
                    license: "[Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0)",
                    credit: "[FluidInference](https://huggingface.co/FluidInference/cohere-transcribe-2.0-coreml) converted the [Cohere Labs model](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) to Core ML. Rich Soft also converted and quantized the original decoder for faster transcription."
                )
                Divider().padding(.horizontal, 16)
                ModelLicenseRow(
                    logo: .nvidiaLogo, name: "Parakeet Ultra",
                    license: "[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)",
                    credit: "[Moondream](https://huggingface.co/moondream/parakeet-ultra) further trained [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) to create Parakeet Ultra. [FluidInference](https://huggingface.co/FluidInference/parakeet-ultra-coreml) converted it to Core ML. It comes with NVIDIA Parakeet CTC 110M, [converted by FluidInference](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml), which finds words from your vocabulary."
                )
                Divider().padding(.horizontal, 16)
                ModelLicenseRow(
                    logo: .haasLogo, name: "Haas-ja 1.5",
                    license: "[Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0)",
                    credit: "[Third Intelligence](https://huggingface.co/third-intelligence/Haas-ja-v1.5) made the model and converted it to Core ML. It runs on a modified version of [their software](https://github.com/third-intelligence/Haas-ASR)."
                )
                Divider().padding(.horizontal, 16)
                ModelLicenseRow(
                    logo: .gigaChatLogo, name: "GigaAM v4",
                    license: "[MIT](https://github.com/salute-developers/GigaAM/blob/main/LICENSE)",
                    credit: "[GigaAM](https://huggingface.co/ai-sage/GigaAM-v4) © 2026 Giga. Converted to Core ML by [smkrv](https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml) and [igyo](https://huggingface.co/igyo/gigaam-v4-coreml). The decoder is based on [work](https://huggingface.co/beshkenadze/gigaam-v4-coreml) © 2026 Aleksandr Beshkenadze."
                )
            }
            .cardBackground()

            Text("Speaker Identification")
                .font(.headline)
                .padding(.top, 8)
            ModelLicenseRow(
                logo: .nvidiaLogo, name: "Nemotron 3 Diarization",
                license: "[OpenMDW 1.1](https://github.com/OpenMDW/OpenMDW/blob/main/1.1/LICENSE.OpenMDW-1.1)",
                credit: "[FluidInference](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml) converted [NVIDIA’s speaker diarization model](https://huggingface.co/nvidia/Nemotron-3-Diarization) to Core ML."
            )
            .cardBackground()
        }
    }
}

private struct ModelLicenseRow: View {
    let logo: ImageResource
    let name: String
    let license: LocalizedStringKey
    let credit: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(logo)
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .foregroundStyle(.primary.opacity(0.85))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: name)
                        .fontWeight(.medium)
                    Spacer(minLength: 12)
                    Text(license)
                }
                .font(.callout)
                Text(credit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

#Preview {
    ModelLicensesView {}
        .padding()
        .frame(width: 620)
}
