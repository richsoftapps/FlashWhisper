//
//  TopBar.swift
//  FlashWhisper
//

import SwiftUI

/// What the next recording or file will use, above every page: where the
/// sound comes from, what turns it into text, and in which language.
struct TopBar: View {
    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            MicrophoneMenu()
            ModelMenu()
            // The shortest of the three: the long names give way first.
            LanguageMenu()
                .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        // It lies where the title bar would be, so it moves the window too.
        .background {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
        }
    }
}

private struct MicrophoneMenu: View {
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""

    var body: some View {
        let microphones = ConnectedMicrophones.shared
        let isDisconnected = microphones.isDisconnected(microphoneUID)
        let name = microphones.nameInUse(for: microphoneUID)
        TopBarMenu(value: Text(verbatim: name)) {
            MicrophoneOptions()
                .pickerStyle(.inline)
                .labelsHidden()
        } icon: {
            Image(systemName: isDisconnected ? "microphone.slash" : "microphone")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isDisconnected ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        } caption: {
            Text("Microphone")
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
        TopBarMenu(value: value) {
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
                ProgressView().controlSize(.small)
            } else if let model, !hasFailed {
                EngineIcon(engineID: model.engineID, size: 18)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
            }
        } caption: {
            // A model that is ready needs no words.
            if model != nil, models.loadState == .loading {
                ModelLoadStatusText()
            } else if model != nil, hasFailed {
                Text("Failed to load")
            } else {
                Text("Model")
            }
        }
        .overlay(alignment: .bottom) {
            if model != nil {
                ModelLoadProgressBar()
                    .controlSize(.mini)
                    .padding(.horizontal, 18)
                    .allowsHitTesting(false)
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
    @AppStorage(SettingsKey.dictationLanguage) private var language = ""
    @State private var editsFavorites = false

    var body: some View {
        let model = models.selectedModel
        let value = LanguagePicker.title(of: LanguagePicker.resolved(language, for: model))
        TopBarMenu(value: value) {
            // At the top: the end of a hundred languages is out of sight.
            Button { editsFavorites = true } label: {
                Label("Edit Favorites…", systemImage: "star")
            }
            Divider()
            LanguageOptions(model: model, selection: $language)
                .pickerStyle(.inline)
                .labelsHidden()
        } icon: {
            Image(systemName: "globe")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        } caption: {
            Text("Language")
        }
        .disabled(model == nil)
        .favoriteLanguagesEditor(isPresented: $editsFavorites, model: model)
        .help("The language spoken in dictations, meetings and imported files")
        .accessibilityLabel("Language")
        .accessibilityValue(value)
    }
}

/// A capsule with an icon, a small caption and the current choice under it,
/// which opens a menu.
private struct TopBarMenu<Items: View, Icon: View, Caption: View>: View {
    let value: Text
    @ViewBuilder var items: Items
    @ViewBuilder var icon: Icon
    @ViewBuilder var caption: Caption

    @State private var isHovered = false

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 8) {
                icon
                    .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 0) {
                    caption
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    value
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                }
                .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .modifier(CapsuleBackground(isHovered: isHovered))
        .onHover { isHovered = $0 }
    }
}

/// Liquid Glass where the system has it.
private struct CapsuleBackground: ViewModifier {
    let isHovered: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .background(.primary.opacity(isHovered ? 0.1 : 0.06), in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
        }
    }
}

#Preview {
    TopBar()
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
        .frame(width: 660)
}
