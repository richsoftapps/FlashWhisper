//
//  LanguagePicker.swift
//  FlashWhisper
//

import SwiftUI

/// Chooses the spoken language for a model, or lets the model detect it.
/// Favorites come first, then the languages the Mac is set to: they are the
/// likeliest of the rest.
struct LanguagePicker: View {
    /// The model that will transcribe; its languages are the ones offered.
    let model: SpeechModel?
    /// A BCP-47 code, or empty for auto-detect.
    @Binding var selection: String

    @AppStorage(SettingsKey.favoriteLanguages) private var favorites = Favorites()
    @State private var editsFavorites = false

    var body: some View {
        let resolved = Self.resolved(selection, for: model)
        Menu {
            // At the top: the end of a hundred languages is out of sight.
            Button { editsFavorites = true } label: {
                Label("Edit Favorites…", systemImage: "star")
            }
            Divider()
            Picker("Language", selection: Binding { resolved } set: { selection = $0 }) {
                Text("Auto-detect").tag("")
                let groups = groups
                if !groups.favorites.isEmpty {
                    Section("Favorites") { options(groups.favorites) }
                }
                if !groups.preferred.isEmpty {
                    Section("Languages of This Mac") { options(groups.preferred) }
                }
                if !groups.others.isEmpty {
                    if groups.favorites.isEmpty, groups.preferred.isEmpty {
                        Section { options(groups.others) }
                    } else {
                        Section("Other Languages") { options(groups.others) }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if resolved.isEmpty {
                Text("Auto-detect")
            } else {
                Text(verbatim: SpokenLanguage(code: resolved).name)
            }
        }
        .fixedSize()
        .disabled(model == nil)
        .accessibilityLabel("Language")
        .accessibilityValue(resolved.isEmpty ? Text("Auto-detect") : Text(verbatim: SpokenLanguage(code: resolved).name))
        .appPopover(isPresented: $editsFavorites) {
            FavoritesEditor(
                title: "Favorite Languages", othersTitle: "Other Languages", items: SpokenLanguage.all(of: model),
                name: \.name, matches: { $0.matches($1) }, favorites: $favorites
            ) { Text(verbatim: $0.name) }
        }
    }

    /// The stored choice, or auto-detect if the model does not know it.
    static func resolved(_ stored: String, for model: SpeechModel?) -> String {
        model?.selectableLanguages.contains(stored) == true ? stored : ""
    }

    private func options(_ languages: [SpokenLanguage]) -> some View {
        ForEach(languages) { Text(verbatim: $0.name).tag($0.code) }
    }

    /// Every language of the model, each in one group only.
    private var groups: (favorites: [SpokenLanguage], preferred: [SpokenLanguage], others: [SpokenLanguage]) {
        let (starred, rest) = favorites.split(SpokenLanguage.all(of: model), id: \.code)
        var seen = Set<String>()
        let preferred = Locale.preferredLanguages
            .compactMap { Locale(identifier: $0).language.languageCode?.identifier }
            .filter { seen.insert($0).inserted }
            .compactMap { code in rest.first { $0.code == code } }
        return (starred, preferred, rest.filter { !preferred.contains($0) })
    }
}

/// A language a model can transcribe.
struct SpokenLanguage: Identifiable, Hashable {
    /// BCP-47.
    let code: String
    /// In the Mac's language.
    let name: String

    var id: String { code }

    init(code: String) {
        self.code = code
        name = Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    /// The languages of `model`, by name.
    static func all(of model: SpeechModel?) -> [SpokenLanguage] {
        (model?.selectableLanguages ?? [])
            .map { SpokenLanguage(code: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Also finds a language by its own name for itself, or its code.
    func matches(_ search: String) -> Bool {
        let search = search.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return true }
        let ownName = Locale(identifier: code).localizedString(forLanguageCode: code) ?? ""
        return name.localizedStandardContains(search) || ownName.localizedStandardContains(search)
            || code.caseInsensitiveCompare(search) == .orderedSame
    }
}
