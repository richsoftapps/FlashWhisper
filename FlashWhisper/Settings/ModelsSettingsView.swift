//
//  ModelsSettingsView.swift
//  FlashWhisper
//

import CohereNanoKit
import SwiftUI

/// Lists every speech model: download, pick the one to use, star, delete.
/// The order stays the same, so that a star does not move the row under it.
struct ModelsSettingsView: View {
    var onShowLicenses: () -> Void

    @Environment(SpeechModelManager.self) private var manager
    @AppStorage(SettingsKey.favoriteModels) private var favorites = Favorites()
    @AppStorage(SettingsKey.modelIdleTime) private var idleTime = ModelIdleTime.never
    @State private var editsFavorites = false
    /// A model waiting for the user to agree to delete it.
    @State private var pendingDelete: SpeechModel?
    @State private var deleteError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Favorites come first in menus.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button { editsFavorites = true } label: {
                    Label("Edit Favorites…", systemImage: "star.fill")
                }
                .appPopover(isPresented: $editsFavorites) { favoritesEditor }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(manager.models) { model in
                    if model.id != manager.models.first?.id {
                        Divider().padding(.horizontal, 16)
                    }
                    ModelRow(
                        model: model,
                        state: manager.installState(of: model),
                        isSelected: manager.selectedModelID == model.id,
                        isFavorite: $favorites[model.id],
                        loadState: manager.loadState,
                        onDownload: { manager.download(model) },
                        onCancel: { manager.cancelDownload(of: model) },
                        onSelect: { manager.selectedModelID = model.id },
                        onReload: { manager.preloadSelectedModel() },
                        onDelete: { pendingDelete = model }
                    )
                    .background(
                        Color.accentColor.opacity(isInUse(model) ? 0.08 : 0),
                        in: rowShape(of: model)
                    )
                }
            }
            .cardBackground()

            SettingsSection(title: "Memory") {
                SettingsRow(
                    title: "Keep models ready for",
                    help: "A model in memory transcribes at once, but takes up memory. After this long without use it is let go, and loads again when you start a dictation."
                ) {
                    Picker("Keep models ready for", selection: $idleTime) {
                        ForEach(ModelIdleTime.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            .padding(.top, 12)

            Button("Model Licenses", action: onShowLicenses)
                .buttonStyle(.link)
                .font(.caption)
                .padding(.horizontal, 4)

            if let deleteError {
                Text(deleteError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 4)
            }
        }
        .task { await manager.refresh() }
        .onChange(of: idleTime) { _, time in manager.idleDuration = time.duration }
        .confirmationDialog(
            pendingDelete.map { Text("Delete \($0.name)?") } ?? Text(verbatim: ""),
            isPresented: Binding { pendingDelete != nil } set: { if !$0 { pendingDelete = nil } },
            presenting: pendingDelete
        ) { model in
            Button("Delete", role: .destructive) { delete(model) }
            Button("Cancel", role: .cancel) {}
        } message: { model in
            Text("To use it again you have to download \(model.downloadSize.formatted(.byteCount(style: .file))).")
        }
    }

    private var favoritesEditor: some View {
        FavoritesEditor(
            title: "Favorite Models", othersTitle: "Other Models", items: manager.models, name: \.name,
            matches: { $0.name.localizedStandardContains($1) }, favorites: $favorites
        ) { model in
            HStack(spacing: 8) {
                EngineIcon(engineID: model.engineID, size: 18)
                Text(verbatim: model.name)
            }
        }
    }

    private func isInUse(_ model: SpeechModel) -> Bool {
        manager.selectedModelID == model.id && manager.installState(of: model) == .installed
    }

    /// Follows the card's corners where the row touches them.
    private func rowShape(of model: SpeechModel) -> UnevenRoundedRectangle {
        let top: CGFloat = model.id == manager.models.first?.id ? 14 : 0
        let bottom: CGFloat = model.id == manager.models.last?.id ? 14 : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top
        )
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
    @Binding var isFavorite: Bool
    /// State of the selected model in memory; only read for the selected row.
    let loadState: SpeechModelManager.LoadState
    var onDownload: () -> Void
    var onCancel: () -> Void
    var onSelect: () -> Void
    var onReload: () -> Void
    var onDelete: () -> Void

    private static let iconSize: CGFloat = 28
    private static let iconSpacing: CGFloat = 12
    private static let starSize: CGFloat = 20

    private var isInUse: Bool { state == .installed && isSelected }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            summaryLine
            // Only the model in use shows its mode, on a line of its own, so
            // the controls on the right line up from row to row.
            if isInUse, model.engineID == CohereEngine.engineID {
                CohereTranscriptModePicker(model: model)
                    .padding(.leading, Self.starSize + Self.iconSize + Self.iconSpacing * 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var summaryLine: some View {
        HStack(spacing: Self.iconSpacing) {
            FavoriteButton(name: model.name, isFavorite: $isFavorite)
            EngineIcon(engineID: model.engineID, size: Self.iconSize)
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
                            .font(.callout.weight(.medium))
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
                .help("Delete model")
                .padding(.leading, 4)
            }
        }
        .controlSize(.small)
    }
}

private struct CohereTranscriptModePicker: View {
    let model: SpeechModel
    @AppStorage private var mode: CohereTranscriptMode

    init(model: SpeechModel) {
        self.model = model
        _mode = AppStorage(wrappedValue: .verbatim, SettingsKey.cohereTranscriptMode(for: model.id))
    }

    var body: some View {
        HStack(spacing: 10) {
            Picker("Mode", selection: $mode) {
                Text("Verbatim").tag(CohereTranscriptMode.verbatim)
                Text("Clean").tag(CohereTranscriptMode.clean)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Transcript mode for \(model.name)")

            Group {
                switch mode {
                case .verbatim: Text("Keeps filler words and repetitions")
                case .clean: Text("Reduces filler words and repetitions")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .help("Applies to dictation, meetings, and imported files.")
    }
}

#if DEBUG
#Preview {
    ModelsSettingsView {}
        .environment(SpeechModelManager(engines: [PreviewTranscriptionEngine(installed: ["preview/large"])]))
        .padding()
        .frame(width: 620)
}
#endif
