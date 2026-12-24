//
//  RetranscribeSheet.swift
//  FlashWhisper
//

import SwiftUI

/// Asks how to transcribe a saved recording again: with which model, and in
/// which language or with the language detected.
struct RetranscribeSheet: View {
    let title: String
    /// Starts the work with the chosen language, `nil` for auto-detect.
    var onStart: (SpeechModel.ID, String?) -> Void
    @State private var modelID: SpeechModel.ID?
    @State private var draftLanguage = ""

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
                    Text(verbatim: title)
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

            Text("Compare the result before replacing your transcript. This choice only affects this recording.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Transcribe Again") {
                    guard let selectedModel else { return }
                    storedLanguage = draftLanguage
                    onStart(selectedModel.id, language.isEmpty ? nil : language)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedModel == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            draftLanguage = storedLanguage
            modelID = models.selectedModelID
        }
        .task {
            await models.refresh()
            if selectedModel == nil { modelID = installedModels.first?.id }
        }
    }

    // MARK: Model

    private var installedModels: [SpeechModel] {
        models.models.filter { models.installState(of: $0) == .installed }
    }

    /// The model in use, if it is on disk.
    private var selectedModel: SpeechModel? {
        installedModels.first { $0.id == modelID }
    }

    @ViewBuilder
    private var modelPicker: some View {
        if installedModels.isEmpty {
            Text("No model has been downloaded.")
                .foregroundStyle(.secondary)
        } else {
            Picker("Model", selection: $modelID) {
                ModelPickerOptions(models: installedModels)
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    // MARK: Language

    /// The stored choice, or auto-detect if the model in use does not know it.
    private var language: String {
        LanguagePicker.resolved(draftLanguage, for: selectedModel)
    }

    private var languagePicker: some View {
        LanguagePicker(model: selectedModel, selection: $draftLanguage)
    }

    private var languageNote: Text {
        if let only = selectedModel?.selectableLanguages, only.count == 1, let code = only.first {
            Text("This model only knows \(Locale.current.localizedString(forLanguageCode: code) ?? code).")
        } else if let selectedModel, !draftLanguage.isEmpty, language.isEmpty {
            Text("\(selectedModel.name) does not support \(SpokenLanguage(code: draftLanguage).name). It goes by the language it detects instead.")
        } else if language.isEmpty {
            Text("The model works out the language. Name it if the transcript came out in the wrong one.")
        } else if let count = selectedModel?.selectableLanguages.count {
            Text("This model knows \(count) languages.")
        } else {
            Text(verbatim: "")
        }
    }
}
