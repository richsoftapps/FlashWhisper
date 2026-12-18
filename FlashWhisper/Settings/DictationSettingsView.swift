//
//  DictationSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Dictation pane: which model listens, in which language, and how the
/// text is put into the app in front.
struct DictationSettingsView: View {
    /// Switches Settings to the Models pane.
    var onOpenModels: () -> Void

    @Environment(SpeechModelManager.self) private var models
    @AppStorage(SettingsKey.dictationLanguage) private var language = ""
    @AppStorage(SettingsKey.autocapitalizeInsert) private var autocapitalizes = SettingsDefault.autocapitalizeInsert

    private static let controlWidth: CGFloat = 250

    var body: some View {
        VStack(spacing: 10) {
            DictationSettingsCard {
                DictationSettingsRow(
                    title: "Voice Model",
                    help: "The model that turns your voice into text. Download more in Models."
                ) {
                    modelPicker
                }
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .padding(8)

                DictationSettingsRow(
                    title: "Language",
                    help: "The language you speak. With Auto-detect the model works it out, which can go wrong in a short dictation."
                ) {
                    LanguagePicker(model: selectedModel, selection: $language)
                        .labelsHidden()
                        .frame(width: Self.controlWidth)
                }
            }

            DictationSettingsCard {
                DictationSettingsRow(
                    title: "Autocapitalize Insert",
                    help: "Starts the text with a capital letter at the beginning of a sentence, and with a small letter when it continues one. Needs an app that lets FlashWhisper read the text before the cursor; elsewhere the text is inserted as the model wrote it."
                ) {
                    Toggle("Autocapitalize Insert", isOn: $autocapitalizes)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
        }
        .task { await models.refresh() }
    }

    // MARK: Model

    private var installedModels: [SpeechModel] {
        models.models.filter { models.installState(of: $0) == .installed }
    }

    /// The model in use, if it is on disk.
    private var selectedModel: SpeechModel? {
        installedModels.first { $0.id == models.selectedModelID }
    }

    @ViewBuilder
    private var modelPicker: some View {
        if installedModels.isEmpty {
            Button("Download a Model…", action: onOpenModels)
        } else {
            HStack(spacing: 8) {
                if let selectedModel {
                    EngineIcon(engineID: selectedModel.engineID, size: 20)
                }
                // Choosing one here puts it in use everywhere, as in Models.
                Picker("Voice Model", selection: Binding { models.selectedModelID } set: { models.selectedModelID = $0 }) {
                    if selectedModel == nil {
                        Text("None").tag(models.selectedModelID)
                        Divider()
                    }
                    ForEach(installedModels) { model in
                        Text(verbatim: model.name).tag(Optional(model.id))
                    }
                }
                .labelsHidden()
            }
            .frame(width: Self.controlWidth)
        }
    }
}

private struct DictationSettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
            }
    }
}

/// A title with an optional ⓘ on the left, and its control on the right.
private struct DictationSettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    var help: LocalizedStringKey?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout.weight(.medium))
            if let help {
                InfoButton(text: help)
            }
            Spacer(minLength: 12)
            control
        }
        .frame(minHeight: 24)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A small ⓘ that explains a setting in a popover.
struct InfoButton: View {
    let text: LocalizedStringKey
    @State private var isShown = false

    var body: some View {
        Button {
            isShown = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About this setting")
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(width: 300)
        }
    }
}

#if DEBUG
#Preview {
    DictationSettingsView {}
        .environment(SpeechModelManager(engines: [PreviewTranscriptionEngine(installed: ["preview/large"])]))
        .padding()
        .frame(width: 620)
}
#endif
