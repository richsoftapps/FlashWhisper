//
//  ModelsSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// Lists every speech model: download, pick the one to use, delete.
struct ModelsSettingsView: View {
    @Environment(SpeechModelManager.self) private var manager
    @State private var deleteError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                ForEach(manager.models) { model in
                    if model.id != manager.models.first?.id {
                        Divider().padding(.horizontal, 16)
                    }
                    ModelRow(
                        model: model,
                        state: manager.installState(of: model),
                        isSelected: manager.selectedModelID == model.id,
                        loadState: manager.loadState,
                        onDownload: { manager.download(model) },
                        onCancel: { manager.cancelDownload(of: model) },
                        onSelect: { manager.selectedModelID = model.id },
                        onReload: { manager.preloadSelectedModel() },
                        onDelete: { delete(model) }
                    )
                }
            }
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
            }

            // Parakeet's license asks for this credit.
            Text("Parakeet Ultra is based on [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), further trained by [Moondream](https://huggingface.co/moondream/parakeet-ultra) and converted to Core ML by [FluidInference](https://huggingface.co/FluidInference/parakeet-ultra-coreml). Licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            if let deleteError {
                Text(deleteError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 4)
            }
        }
        .task { await manager.refresh() }
    }

    private func delete(_ model: SpeechModel) {
        Task {
            do {
                try await manager.delete(model)
                deleteError = nil
            } catch {
                deleteError = error.localizedDescription
            }
        }
    }
}

private struct ModelRow: View {
    let model: SpeechModel
    let state: SpeechModelManager.InstallState
    let isSelected: Bool
    /// State of the selected model in memory; only read for the selected row.
    let loadState: SpeechModelManager.LoadState
    var onDownload: () -> Void
    var onCancel: () -> Void
    var onSelect: () -> Void
    var onReload: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            EngineIcon(engineID: model.engineID)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.name)
                    .font(.callout.weight(.medium))
                Text(verbatim: "\(model.summary) · \(model.downloadSize.formatted(.byteCount(style: .file)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if state == .installed, isSelected, case .failed(let message) = loadState {
                    Text(verbatim: message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .failed(let message) = state {
                    Text(verbatim: message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            switch state {
            case .notInstalled:
                Button("Download", action: onDownload)
            case .failed:
                Button("Try Again", action: onDownload)
            case .downloading(let progress):
                ProgressView(value: progress)
                    .frame(width: 110)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel download")
            case .preparing:
                ProgressView()
                    .controlSize(.small)
                Text("Getting ready…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel download")
            case .installed:
                if isSelected {
                    // Chosen is not yet usable: say so until it is in memory.
                    switch loadState {
                    case .loading:
                        ModelLoadProgressBar()
                            .frame(width: 110)
                        ModelLoadStatusText()
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    case .failed:
                        Button("Try Again", action: onReload)
                    case .loaded, .unloaded:
                        Label("In use", systemImage: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                    }
                } else {
                    Button("Use", action: onSelect)
                }
                Button(action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Delete model")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

#if DEBUG
#Preview {
    ModelsSettingsView()
        .environment(SpeechModelManager(engines: [PreviewTranscriptionEngine(installed: ["preview/large"])]))
        .padding()
        .frame(width: 620)
}
#endif
