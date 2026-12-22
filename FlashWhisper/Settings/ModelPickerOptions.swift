//
//  ModelPickerOptions.swift
//  FlashWhisper
//

import SwiftUI

/// The models to choose from in a `Picker` of model ids, the favorites first.
struct ModelPickerOptions: View {
    let models: [SpeechModel]

    @AppStorage(SettingsKey.favoriteModels) private var favorites = Favorites()

    var body: some View {
        let (starred, others) = favorites.split(models, id: \.id)
        // With all or none of them starred there is nothing to tell apart.
        if starred.isEmpty || others.isEmpty {
            options(models)
        } else {
            Section("Favorites") { options(starred) }
            Section("Other Models") { options(others) }
        }
    }

    private func options(_ models: [SpeechModel]) -> some View {
        ForEach(models) { model in
            ModelMenuLabel(model: model).tag(Optional(model.id))
        }
    }
}
