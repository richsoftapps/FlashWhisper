//
//  DictationSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Dictation pane: which model listens, in which language, how the text
/// is put into the app in front, and whether speakers are told apart.
struct DictationSettingsView: View {
    /// Switches Settings to the Models pane.
    var onOpenModels: () -> Void

    @Environment(SpeechModelManager.self) private var models
    @AppStorage(SettingsKey.dictationLanguage) private var language = ""
    @AppStorage(SettingsKey.autocapitalizeInsert) private var autocapitalizes = SettingsDefault.autocapitalizeInsert
    @AppStorage(SettingsKey.identifySpeakersOnImport) private var identifiesSpeakers = false

    var body: some View {
        VStack(spacing: settingsSectionSpacing) {
            SettingsSection(title: "Transcription") {
                SettingsRow(
                    title: "Model",
                    help: "The model that turns speech into text, for dictation and imported files. Download more in Models, and star the ones you switch between to have them first in the menu."
                ) {
                    modelPicker
                }
                SettingsRow(
                    title: "Language",
                    help: "The language spoken in dictations, meetings and imported files. With Auto-detect the model works it out, which can go wrong in a short dictation.",
                    error: LanguageMismatch(language: language, models: models).map {
                        String(localized: "\($0.model.name) does not support \($0.language.name). It goes by the language it detects instead.")
                    }
                ) {
                    LanguagePicker(model: selectedModel, selection: $language)
                }
            }

            SettingsSection(title: "Text") {
                SettingsToggle(
                    title: "Match capitalization to the text before",
                    help: "Starts the text with a capital letter at the beginning of a sentence, and with a small letter when it continues one. Needs an app that lets FlashWhisper read the text before the cursor; elsewhere the text is inserted as the model wrote it.",
                    isOn: $autocapitalizes
                )
            }

            DictationProfilesView()

            SettingsSection(title: "Speakers") {
                SettingsToggle(
                    title: "Identify speakers automatically",
                    detail: "Labels who is speaking in dictations and imported files, in your history. Needs a one-time download of about 190 MB.",
                    help: "Dictated text is still inserted at once, without labels. Meetings always have their speakers identified, whatever is chosen here.",
                    isOn: $identifiesSpeakers
                )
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
            // Choosing one here puts it in use everywhere, as in Models.
            Picker("Transcription Model", selection: Binding { models.selectedModelID } set: { models.selectedModelID = $0 }) {
                if selectedModel == nil {
                    Text("None").tag(models.selectedModelID)
                    Divider()
                }
                ModelPickerOptions(models: installedModels)
            }
            .labelsHidden()
            .fixedSize()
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
