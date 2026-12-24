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

    @State private var editsFavorites = false

    var body: some View {
        // The choice as it was made, even if the model does not know it: what
        // that means is said beside the menu.
        Menu {
            LanguageOptions(model: model, selection: $selection, showsMismatch: true) { editsFavorites = true }
        } label: {
            Self.title(of: selection)
        }
        .fixedSize()
        .disabled(model == nil)
        .accessibilityLabel("Language")
        .accessibilityValue(Self.title(of: selection))
        .favoriteLanguagesEditor(isPresented: $editsFavorites, model: model)
    }

    /// What a choice is called: a BCP-47 code, or empty for auto-detect.
    static func title(of code: String) -> Text {
        code.isEmpty ? Text("Auto-detect") : Text(verbatim: SpokenLanguage(code: code).name)
    }

    /// The stored choice, or auto-detect if the model does not know it.
    static func resolved(_ stored: String, for model: SpeechModel?) -> String {
        model?.selectableLanguages.contains(stored) == true ? stored : ""
    }
}

extension View {
    /// The popover that chooses which languages of `model` come first.
    func favoriteLanguagesEditor(isPresented: Binding<Bool>, model: SpeechModel?) -> some View {
        modifier(FavoriteLanguagesEditor(isPresented: isPresented, model: model))
    }
}

private struct FavoriteLanguagesEditor: ViewModifier {
    @Binding var isPresented: Bool
    let model: SpeechModel?

    @AppStorage(SettingsKey.favoriteLanguages) private var favorites = Favorites()

    func body(content: Content) -> some View {
        content.appPopover(isPresented: $isPresented) {
            FavoritesEditor(
                title: "Favorite Languages", othersTitle: "Other Languages", items: SpokenLanguage.all(of: model),
                name: \.name, matches: { $0.matches($1) }, favorites: $favorites
            ) { Text(verbatim: $0.name) }
        }
    }
}

/// The chosen language when the model in use does not know it, so that it
/// goes by what it detects instead.
struct LanguageMismatch {
    let language: SpokenLanguage
    let model: SpeechModel
    /// Models on this Mac that know the language, the likeliest first.
    let alternatives: [SpeechModel]

    /// - Returns: `nil` when all is well, or there is no model to go by.
    init?(language code: String, models: SpeechModelManager) {
        guard !code.isEmpty, let model = models.selectedModel, !model.selectableLanguages.contains(code) else { return nil }
        language = SpokenLanguage(code: code)
        self.model = model
        alternatives = models.firstModels(for: code).filter { models.installState(of: $0) == .installed }
    }
}

/// The ways out of a mismatch, on top of a menu of languages.
struct LanguageMismatchOptions: View {
    let mismatch: LanguageMismatch
    /// Shows the models to download.
    var onOpenModels: () -> Void

    @Environment(SpeechModelManager.self) private var models

    var body: some View {
        Section("\(mismatch.model.name) does not support \(mismatch.language.name)") {
            ForEach(mismatch.alternatives) { model in
                Button("Use \(model.name)") { models.selectedModelID = model.id }
            }
            if mismatch.alternatives.isEmpty {
                Button("Download a Model for \(mismatch.language.name)…", action: onOpenModels)
            }
        }
    }
}

/// The languages of a model as the items of a menu, the one in use checked.
///
/// Toggles rather than a `Picker`, which cannot have a button between its
/// options.
struct LanguageOptions: View {
    let model: SpeechModel?
    /// A BCP-47 code, or empty for auto-detect.
    @Binding var selection: String
    /// Leaves every item unchecked while the choice is not one of them,
    /// instead of checking Auto-detect, which nobody chose.
    var showsMismatch = false
    /// Opens the favorites editor. `nil` leaves the item out, where there is
    /// no window to show the editor in.
    var onEditFavorites: (() -> Void)?

    @AppStorage(SettingsKey.favoriteLanguages) private var favorites = Favorites()

    var body: some View {
        let groups = groups
        option("")
        if !groups.favorites.isEmpty {
            Section("Favorites") {
                options(groups.favorites)
                editButton
            }
        } else if onEditFavorites != nil {
            Section { editButton }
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

    /// Right under the favorites: the end of a hundred languages is out of sight.
    @ViewBuilder
    private var editButton: some View {
        if let onEditFavorites {
            Button(action: onEditFavorites) {
                Label("Edit Favorites…", systemImage: "star")
            }
        }
    }

    private func options(_ languages: [SpokenLanguage]) -> some View {
        ForEach(languages) { option($0.code) }
    }

    private func option(_ code: String) -> some View {
        // Choosing the one in use again keeps it.
        let current = showsMismatch ? selection : LanguagePicker.resolved(selection, for: model)
        return Toggle(isOn: Binding { current == code } set: { _ in selection = code }) {
            LanguagePicker.title(of: code)
        }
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
