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
            HStack(spacing: 8) {
                if let selectedModel {
                    EngineIcon(engineID: selectedModel.engineID, size: 16)
                }
                // Choosing one here puts it in use everywhere, as in Settings.
                Picker("Model", selection: Binding { models.selectedModelID } set: { models.selectedModelID = $0 }) {
                    ForEach(installedModels) { model in
                        Text(verbatim: model.name).tag(Optional(model.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    // MARK: Language

    /// The stored choice, or auto-detect if the model in use does not know it.
    private var language: String {
        selectedModel?.selectableLanguages.contains(storedLanguage) == true ? storedLanguage : ""
    }

    /// Languages of the model in use, by their name in the Mac's language.
    private var languages: [(code: String, name: String)] {
        (selectedModel?.selectableLanguages ?? [])
            .map { (code: $0, name: Self.name(of: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The languages the Mac is set to, which are the likeliest to be spoken.
    private var preferredLanguages: [(code: String, name: String)] {
        var seen = Set<String>()
        let codes = Locale.preferredLanguages
            .compactMap { Locale(identifier: $0).language.languageCode?.identifier }
            .filter { seen.insert($0).inserted }
        return codes.compactMap { code in languages.first { $0.code == code } }
    }

    private var languagePicker: some View {
        Picker("Language", selection: Binding { language } set: { storedLanguage = $0 }) {
            Text("Auto-detect").tag("")
            let preferred = preferredLanguages
            if !preferred.isEmpty {
                Divider()
                ForEach(preferred, id: \.code) { language in
                    Text(verbatim: language.name).tag(language.code)
                }
            }
            Divider()
            ForEach(languages.filter { language in !preferred.contains { $0.code == language.code } }, id: \.code) {
                Text(verbatim: $0.name).tag($0.code)
            }
        }
        .labelsHidden()
        .fixedSize()
        .disabled(selectedModel == nil)
    }

    private var languageNote: Text {
        if language.isEmpty {
            Text("The model works out the language. Name it if the transcript came out in the wrong one.")
        } else if let count = selectedModel?.selectableLanguages.count {
            Text("This model knows \(count) languages.")
        } else {
            Text(verbatim: "")
        }
    }

    private static func name(of code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}
