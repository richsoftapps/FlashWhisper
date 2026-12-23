//
//  ModelsSettingsView.swift
//  FlashWhisper
//

import CohereNanoKit
import SwiftUI

/// Lists every speech model: those on this Mac first, then those to download.
/// Within each group the order stays the same, so that a star does not move
/// the row under it.
struct ModelsSettingsView: View {
    var onShowLicenses: () -> Void

    @Environment(SpeechModelManager.self) private var manager
    @AppStorage(SettingsKey.favoriteModels) private var favorites = Favorites()
    @AppStorage(SettingsKey.modelIdleTime) private var idleTime = ModelIdleTime.never
    @AppStorage(SettingsKey.dictationLanguage) private var dictationLanguage = ""
    @State private var editsFavorites = false
    /// A model waiting for the user to agree to delete it.
    @State private var pendingDelete: SpeechModel?
    @State private var deleteError: String?
    /// Free space on the disk the models go to, or `nil` if it is not known.
    @State private var freeSpace: Int64?

    var body: some View {
        let installed = manager.installedModels
        let recommended = recommendedModel
        let available = availableModels(recommended: recommended)

        VStack(alignment: .leading, spacing: settingsSectionSpacing) {
            if !installed.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        heading("On This Mac", detail: size(of: installed))
                        Spacer(minLength: 0)
                        // Their order only matters between two or more.
                        if installed.count > 1 {
                            Button("Edit Favorites…") { editsFavorites = true }
                                .controlSize(.small)
                                .help("Favorites come first in menus.")
                                .appPopover(isPresented: $editsFavorites) { favoritesEditor(installed) }
                        }
                    }
                    card(of: installed, recommended: nil)
                }
            }

            if !available.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    heading("Available to Download", detail: freeSpace.map {
                        String(localized: "\($0.formatted(.byteCount(style: .file))) free")
                    })
                    if installed.isEmpty {
                        Text("Download a model to start transcribing. It then works offline.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    card(of: available, recommended: recommended)
                }
            }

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

            Button("Model Licenses", action: onShowLicenses)
                .buttonStyle(.link)
                .font(.caption)
                .padding(.horizontal, 4)
        }
        .animation(.easeInOut(duration: 0.2), value: installed)
        .task { await manager.refresh() }
        // Every download and removal changes how much room is left.
        .onChange(of: installed, initial: true) { freeSpace = Self.readFreeSpace() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            freeSpace = Self.readFreeSpace()
        }
        .onChange(of: idleTime) { _, time in manager.idleDuration = time.duration }
        .confirmationDialog(
            pendingDelete.map { Text("Delete \($0.name)?") } ?? Text(verbatim: ""),
            isPresented: Binding { pendingDelete != nil } set: { if !$0 { pendingDelete = nil } },
            presenting: pendingDelete
        ) { model in
            Button("Delete", role: .destructive) { delete(model) }
            Button("Cancel", role: .cancel) {}
        } message: { model in
            let again = Text("To use it again you have to download \(model.downloadSize.formatted(.byteCount(style: .file))).")
            if manager.selectedModelID != model.id {
                again
            } else if let next = replacement(for: model) {
                Text("\(next.name) will be used instead.") + Text(verbatim: " ") + again
            } else {
                Text("You cannot transcribe until you download a model.") + Text(verbatim: " ") + again
            }
        }
        .alert(
            "The model could not be deleted",
            isPresented: Binding { deleteError != nil } set: { if !$0 { deleteError = nil } }
        ) {
            Button("OK") {}
        } message: {
            Text(verbatim: deleteError ?? "")
        }
    }

    private func heading(_ title: LocalizedStringKey, detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func card(of models: [SpeechModel], recommended: SpeechModel?) -> some View {
        VStack(spacing: 0) {
            ForEach(models) { model in
                if model.id != models.first?.id {
                    Divider().padding(.horizontal, 16)
                }
                ModelRow(
                    model: model,
                    state: manager.installState(of: model),
                    isSelected: manager.selectedModelID == model.id,
                    isRecommended: model == recommended,
                    unsupportedLanguage: unsupportedLanguage(of: model),
                    lacksSpace: freeSpace.map { $0 < model.downloadSize } ?? false,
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
                    in: rowShape(of: model, in: models)
                )
            }
        }
        .meetingCard()
    }

    private func favoritesEditor(_ installed: [SpeechModel]) -> some View {
        FavoritesEditor(
            title: "Favorite Models", othersTitle: "Other Models", items: installed, name: \.name,
            matches: { $0.name.localizedStandardContains($1) }, favorites: $favorites
        ) { model in
            HStack(spacing: 8) {
                EngineIcon(engineID: model.engineID, size: 18)
                Text(verbatim: model.name)
            }
        }
    }

    /// The model to point out: only for someone who has none yet for the
    /// language they speak, going by the dictation language or else the Mac's.
    private var recommendedModel: SpeechModel? {
        let language = dictationLanguage.isEmpty
            ? Locale.current.language.languageCode?.identifier ?? "" : dictationLanguage
        guard let first = manager.firstModels(for: language).first,
              manager.installState(of: first) != .installed else { return nil }
        return first
    }

    /// Everything not on this Mac, the recommended one first. A download
    /// stays in its place here until it is done.
    private func availableModels(recommended: SpeechModel?) -> [SpeechModel] {
        let others = manager.models.filter { manager.installState(of: $0) != .installed && $0 != recommended }
        return (recommended.map { [$0] } ?? []) + others
    }

    /// The name of the dictation language if `model` does not know it.
    /// Transcribing would then quietly go by what the model detects.
    private func unsupportedLanguage(of model: SpeechModel) -> String? {
        guard !dictationLanguage.isEmpty, !model.selectableLanguages.contains(dictationLanguage) else { return nil }
        return SpokenLanguage(code: dictationLanguage).name
    }

    private func size(of models: [SpeechModel]) -> String {
        models.reduce(0) { $0 + $1.downloadSize }.formatted(.byteCount(style: .file))
    }

    private static func readFreeSpace() -> Int64? {
        try? URL.applicationSupportDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    private func isInUse(_ model: SpeechModel) -> Bool {
        manager.selectedModelID == model.id && manager.installState(of: model) == .installed
    }

    /// Follows the card's corners where the row touches them.
    private func rowShape(of model: SpeechModel, in models: [SpeechModel]) -> UnevenRoundedRectangle {
        let top: CGFloat = model.id == models.first?.id ? 14 : 0
        let bottom: CGFloat = model.id == models.last?.id ? 14 : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top
        )
    }

    /// The model to go on with once `model`, the one in use, is deleted: one
    /// that knows the dictation language if there is one, favorites first.
    private func replacement(for model: SpeechModel) -> SpeechModel? {
        let (starred, others) = favorites.split(manager.installedModels.filter { $0 != model }, id: \.id)
        let candidates = starred + others
        return candidates.first { unsupportedLanguage(of: $0) == nil } ?? candidates.first
    }

    private func delete(_ model: SpeechModel) {
        let next = manager.selectedModelID == model.id ? replacement(for: model) : nil
        Task {
            do {
                try await manager.delete(model)
                // Unless another was chosen while this one was leaving.
                if let next, manager.selectedModelID == nil, manager.installState(of: next) == .installed {
                    manager.selectedModelID = next.id
                }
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
    let isRecommended: Bool
    /// The dictation language, if the model does not know it.
    let unsupportedLanguage: String?
    /// Whether the disk has no room for the download.
    let lacksSpace: Bool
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

    private var isInUse: Bool { state == .installed && isSelected }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            summaryLine
            // Only the model in use shows its mode, on a line of its own, so
            // the controls on the right line up from row to row.
            if isInUse, model.engineID == CohereEngine.engineID {
                CohereTranscriptModePicker(model: model)
                    .padding(.leading, Self.iconSize + Self.iconSpacing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .contextMenu {
            if state == .installed {
                if !isSelected { Button("Use", action: onSelect) }
                manageItems
            }
        }
    }

    private var summaryLine: some View {
        HStack(spacing: Self.iconSpacing) {
            EngineIcon(engineID: model.engineID, size: Self.iconSize)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: model.name)
                        .font(.callout.weight(.medium))
                    if isRecommended {
                        Text("Recommended")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                }
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if let unsupportedLanguage {
                    // A fact about a model to download, a problem with one to use.
                    note(Text("Does not support \(unsupportedLanguage)"), color: state == .installed ? .orange : .secondary)
                }
                if needsSpace {
                    note(Text("Not enough free space on this Mac"), color: .orange)
                }
                if isInUse, case .failed(let message) = loadState {
                    note(Text(verbatim: message), color: .red)
                }
                if case .failed(let message) = state {
                    note(Text(verbatim: message), color: .red)
                }
            }

            Spacer(minLength: 12)

            controls
        }
        .controlSize(.small)
    }

    /// Whether the model is still to be downloaded, and does not fit.
    private var needsSpace: Bool {
        switch state {
        case .notInstalled, .failed: lacksSpace
        case .downloading, .preparing, .installed: false
        }
    }

    /// What the model is, or how far its download has got.
    private var detail: Text {
        let size = model.downloadSize.formatted(.byteCount(style: .file))
        switch state {
        case .downloading(let progress):
            let done = Int64(Double(model.downloadSize) * progress).formatted(.byteCount(style: .file))
            return Text("\(done) of \(size)")
        case .preparing:
            return Text("Optimizing for this Mac… First time only.")
        case .notInstalled, .installed, .failed:
            return Text(verbatim: "\(model.summary) · \(size)")
        }
    }

    private func note(_ text: Text, color: Color) -> some View {
        text
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var controls: some View {
        switch state {
        case .notInstalled:
            Button("Download", action: onDownload)
                .disabled(lacksSpace)
                .accessibilityLabel("Download \(model.name)")
        case .failed:
            Button("Try Again", action: onDownload)
                .disabled(lacksSpace)
        case .downloading(let progress):
            ProgressView(value: progress)
                .frame(width: 110)
                .accessibilityLabel("Downloading \(model.name)")
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
            cancelButton
        case .preparing:
            ProgressView()
                .controlSize(.small)
            cancelButton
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
                    .accessibilityLabel("Use \(model.name)")
            }
            FavoriteButton(name: model.name, isFavorite: $isFavorite)
            // Deleting is rare and costs a download to undo, so it is not
            // one stray click away from the other buttons.
            Menu {
                manageItems
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .accessibilityLabel("More actions for \(model.name)")
            .help("More")
        }
    }

    @ViewBuilder
    private var manageItems: some View {
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([SpeechModelStorage.directory(for: model)])
        }
        Divider()
        Button("Delete…", role: .destructive, action: onDelete)
    }

    private var cancelButton: some View {
        Button(action: onCancel) {
            Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Cancel download")
        .help("Cancel download")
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
