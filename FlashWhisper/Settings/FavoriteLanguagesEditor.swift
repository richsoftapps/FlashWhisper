//
//  FavoriteLanguagesEditor.swift
//  FlashWhisper
//

import SwiftUI

/// Stars languages, in a popover: a menu cannot hold both a choice and a star.
struct FavoriteLanguagesEditor: View {
    let languages: [SpokenLanguage]
    @Binding var favorites: Favorites

    @State private var search = ""
    @FocusState private var isSearching: Bool

    var body: some View {
        let found = languages.filter { $0.matches(search) }
        VStack(alignment: .leading, spacing: 0) {
            Text("Favorite Languages")
                .font(.headline)
                .padding([.horizontal, .top], 14)
            // A handful is found without searching.
            if languages.count > 8 {
                TextField("Search languages", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearching)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }
            Divider()
                .padding(.top, 10)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(found) { language in
                        HStack {
                            Text(verbatim: language.name)
                                .accessibilityHidden(true)
                            Spacer(minLength: 12)
                            FavoriteButton(name: language.name, isFavorite: $favorites[language.code])
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 3)
                    }
                }
                .padding(.vertical, 6)
            }
            .overlay {
                if found.isEmpty {
                    Text("No languages found")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .frame(width: 260, height: languages.count > 8 ? 340 : CGFloat(languages.count) * 26 + 62)
        .onAppear { isSearching = true }
    }
}

#Preview {
    @Previewable @State var favorites = Favorites(["ko", "ja"])
    FavoriteLanguagesEditor(
        languages: ["de", "en", "es", "fr", "it", "ja", "ko", "pt", "ru", "zh"].map(SpokenLanguage.init),
        favorites: $favorites
    )
}
