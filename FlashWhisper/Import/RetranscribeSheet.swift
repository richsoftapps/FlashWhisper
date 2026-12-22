//
//  RetranscribeSheet.swift
//  FlashWhisper
//

import SwiftUI

/// Asks how to transcribe an imported file again: with which model, and in
/// which language or with the language detected.
struct RetranscribeSheet: View {
    let file: ImportedFile
    /// Starts the work with the chosen language, `nil` for auto-detect.
    var onStart: (String?) -> Void

    @Environment(SpeechModelManager.self) private var models
    @Environment(\.dismiss) private var dismiss
    /// Remembered between files; empty for auto-detect.
    @AppStorage(SettingsKey.retranscribeLanguage) private var storedLanguage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Transcribe Again")
                        .font(.headline)
                    Text(verbatim: file.title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Model")
                        .gridColumnAlignment(.trailing)
                    modelPicker
                }
                GridRow {
                    Text("Language")
                    VStack(alignment: .leading, spacing: 4) {
                        languagePicker
                        languageNote
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Text("The new transcript replaces this one. Speakers and the changes you made to them are lost.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Transcribe Again") {
                    onStart(language.isEmpty ? nil : language)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedModel == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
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
            Text("No model has been downloaded.")
                .foregroundStyle(.secondary)
        } else {
            // Choosing one here puts it in use everywhere, as in Settings.
            Picker("Model", selection: Binding { models.selectedModelID } set: { models.selectedModelID = $0 }) {
                ForEach(installedModels) { model in
                    ModelMenuLabel(model: model).tag(Optional(model.id))
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    // MARK: Language

    /// The stored choice, or auto-detect if the model in use does not know it.
    private var language: String {
        LanguagePicker.resolved(storedLanguage, for: selectedModel)
    }

    private var languagePicker: some View {
        LanguagePicker(model: selectedModel, selection: $storedLanguage)
            .labelsHidden()
            .fixedSize()
    }

    private var languageNote: Text {
        if let only = selectedModel?.selectableLanguages, only.count == 1, let code = only.first {
            Text("This model only knows \(Locale.current.localizedString(forLanguageCode: code) ?? code).")
        } else if language.isEmpty {
            Text("The model works out the language. Name it if the transcript came out in the wrong one.")
        } else if let count = selectedModel?.selectableLanguages.count {
            Text("This model knows \(count) languages.")
        } else {
            Text(verbatim: "")
        }
    }
}
