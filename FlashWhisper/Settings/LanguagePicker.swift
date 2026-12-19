//
//  LanguagePicker.swift
//  FlashWhisper
//

import SwiftUI

/// Chooses the spoken language for a model, or lets the model detect it.
/// The languages the Mac is set to come first: they are the likeliest.
struct LanguagePicker: View {
    /// The model that will transcribe; its languages are the ones offered.
    let model: SpeechModel?
    /// A BCP-47 code, or empty for auto-detect.
    @Binding var selection: String

    var body: some View {
        Picker("Language", selection: Binding { Self.resolved(selection, for: model) } set: { selection = $0 }) {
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
        .disabled(model == nil)
    }

    /// The stored choice, or auto-detect if the model does not know it.
    static func resolved(_ stored: String, for model: SpeechModel?) -> String {
        model?.selectableLanguages.contains(stored) == true ? stored : ""
    }

    /// Languages of the model, by their name in the Mac's language.
    private var languages: [(code: String, name: String)] {
        (model?.selectableLanguages ?? [])
            .map { (code: $0, name: Locale.current.localizedString(forLanguageCode: $0) ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var preferredLanguages: [(code: String, name: String)] {
        var seen = Set<String>()
        let codes = Locale.preferredLanguages
            .compactMap { Locale(identifier: $0).language.languageCode?.identifier }
            .filter { seen.insert($0).inserted }
        return codes.compactMap { code in languages.first { $0.code == code } }
    }
}
