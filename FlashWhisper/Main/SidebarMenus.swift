//
//  SidebarMenus.swift
//  FlashWhisper
//

import SwiftUI

/// What the next recording or file will use, as one group in the sidebar:
/// where the sound comes from, what turns it into text, and in which language.
struct SidebarMenus: View {
    var body: some View {
        VStack(spacing: 0) {
            MicrophoneMenu()
            Divider().padding(.leading, 36)
            ModelMenu()
            Divider().padding(.leading, 36)
            LanguageMenu()
        }
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

private struct MicrophoneMenu: View {
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""

    var body: some View {
        let microphones = ConnectedMicrophones.shared
        let isDisconnected = microphones.isDisconnected(microphoneUID)
        let name = microphones.nameInUse(for: microphoneUID)
        SidebarMenu(value: Text(verbatim: name)) {
            MicrophoneOptions()
                .pickerStyle(.inline)
                .labelsHidden()
        } icon: {
            Image(systemName: isDisconnected ? "microphone.slash" : "microphone")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isDisconnected ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
        .help(isDisconnected ? Text("The chosen microphone is not connected. Using \(name).") : Text(verbatim: name))
        .accessibilityLabel("Microphone")
        .accessibilityValue(Text(verbatim: name))
    }
}

/// Changes the model from a menu of those on disk. Downloading more is a step
/// away, in Settings.
private struct ModelMenu: View {
    @Environment(SpeechModelManager.self) private var models
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        let model = models.selectedModel
        let installed = models.installedModels
        let value = model.map { Text(verbatim: $0.name) } ?? Text("No model selected")
        SidebarMenu(value: value) {
            if !installed.isEmpty {
                // Choosing one here puts it in use everywhere, as in Settings.
                Picker("Transcription Model", selection: Bindable(models).selectedModelID) {
                    ModelPickerOptions(models: installed)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
            }
            Button(installed.isEmpty ? "Download a Model…" : "Manage Models…") {
                navigation.openSettings(.models)
            }
        } icon: {
            if model != nil, models.loadState == .loading {
                ProgressView().controlSize(.mini)
            } else if let model, !hasFailed {
                EngineIcon(engineID: model.engineID, size: 16)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
            }
        } status: {
            // A model that is ready needs no words.
            if model != nil, models.loadState == .loading {
                ModelLoadStatusText()
                ModelLoadProgressBar()
                    .controlSize(.mini)
            } else if model != nil, hasFailed {
                Text("Failed to load")
            }
        }
        .task { await models.refresh() }
        .help(value)
        .accessibilityLabel("Transcription Model")
        .accessibilityValue(value)
    }

    private var hasFailed: Bool {
        if case .failed = models.loadState { return true }
        return false
    }
}

private struct LanguageMenu: View {
    @Environment(SpeechModelManager.self) private var models
    @Environment(AppNavigation.self) private var navigation
    @AppStorage(SettingsKey.dictationLanguage) private var language = ""
    @State private var editsFavorites = false

    var body: some View {
        let model = models.selectedModel
        let mismatch = LanguageMismatch(language: language, models: models)
        let value = LanguagePicker.title(of: language)
        SidebarMenu(value: value) {
            if let mismatch {
                LanguageMismatchOptions(mismatch: mismatch) { navigation.openSettings(.models) }
            }
            LanguageOptions(model: model, selection: $language, showsMismatch: true) { editsFavorites = true }
        } icon: {
            Image(systemName: mismatch == nil ? "globe" : "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(mismatch == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        } status: {
            if mismatch != nil {
                Text("Not supported by this model")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model == nil)
        .favoriteLanguagesEditor(isPresented: $editsFavorites, model: model)
        .help(mismatch.map {
            Text("\($0.model.name) does not support \($0.language.name). It goes by the language it detects instead.")
        } ?? Text("The language spoken in dictations, meetings and imported files"))
        .accessibilityLabel("Language")
        .accessibilityValue(mismatch == nil ? value : Text("\(value), not supported by this model"))
    }
}

/// A row with an icon and the current choice, which opens a menu.
private struct SidebarMenu<Items: View, Icon: View, Status: View>: View {
    let value: Text
    @ViewBuilder var items: Items
    @ViewBuilder var icon: Icon
    /// Small print under the choice, when there is something to say.
    @ViewBuilder var status: Status

    @State private var isHovered = false

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 8) {
                icon
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    // The whole name, on two lines if it has to be.
                    value
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    status
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.primary.opacity(isHovered ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { isHovered = $0 }
    }
}

extension SidebarMenu where Status == EmptyView {
    init(value: Text, @ViewBuilder items: () -> Items, @ViewBuilder icon: () -> Icon) {
        self.init(value: value, items: items, icon: icon) { EmptyView() }
    }
}
