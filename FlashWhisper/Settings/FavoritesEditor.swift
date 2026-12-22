//
//  FavoritesEditor.swift
//  FlashWhisper
//

import SwiftUI

/// Stars models or languages and puts the starred ones in order, in a
/// popover: a menu cannot hold a choice, a star and an order.
struct FavoritesEditor<Item: Identifiable, Label: View>: View where Item.ID == String {
    let title: LocalizedStringKey
    /// Heading of what is not starred.
    let othersTitle: LocalizedStringKey
    let items: [Item]
    /// For VoiceOver.
    let name: (Item) -> String
    /// Whether an item is found by what was typed.
    let matches: (Item, String) -> Bool
    @Binding var favorites: Favorites
    @ViewBuilder let label: (Item) -> Label

    @State private var search = ""
    @FocusState private var isSearching: Bool

    /// A handful is found without searching.
    private var isSearchable: Bool { items.count > 8 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text("Favorites come first in menus. Drag them into the order you want.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 14)
            if isSearchable {
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearching)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }
            Divider()
                .padding(.top, 10)
            list
        }
        .font(.callout)
        .frame(width: 300, height: isSearchable ? 400 : CGFloat(items.count) * 32 + 190)
        .onAppear { isSearching = true }
    }

    private var list: some View {
        let isFiltered = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let found = isFiltered ? items.filter { matches($0, search) } : items
        let (starred, others) = favorites.split(found, id: \.id)
        return List {
            if !isFiltered || !starred.isEmpty {
                Section("Favorites") {
                    if starred.isEmpty {
                        Text("Click a star to add a favorite.")
                            .foregroundStyle(.secondary)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(starred) { item in
                        // Between hits of a search there is no telling where
                        // the hidden ones are.
                        row(item, movesAmong: isFiltered ? [] : starred)
                    }
                    .onMove(perform: isFiltered ? nil : { source, destination in
                        var ids = starred.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        favorites.reorder(ids)
                    })
                }
            }
            if !others.isEmpty {
                Section(othersTitle) {
                    ForEach(others) { row($0, movesAmong: []) }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if found.isEmpty {
                Text("Nothing found")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// - Parameter shown: The favorites the item can change places with.
    private func row(_ item: Item, movesAmong shown: [Item]) -> some View {
        let ids = shown.map(\.id)
        let index = ids.firstIndex(of: item.id)
        let canMoveUp = index.map { $0 > 0 } ?? false
        let canMoveDown = index.map { $0 < ids.count - 1 } ?? false
        return HStack(spacing: 8) {
            FavoriteButton(name: name(item), isFavorite: Binding { favorites[item.id] } set: { isFavorite in
                withAnimation { favorites[item.id] = isFavorite }
            })
            label(item)
                .lineLimit(1)
            Spacer(minLength: 8)
            if ids.count > 1 {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .listRowSeparator(.hidden)
        // The same without dragging.
        .contextMenu {
            if ids.count > 1, let index {
                Button("Move to Top") { move(ids, from: index, to: 0) }
                    .disabled(!canMoveUp)
                Button("Move Up") { move(ids, from: index, to: index - 1) }
                    .disabled(!canMoveUp)
                Button("Move Down") { move(ids, from: index, to: index + 1) }
                    .disabled(!canMoveDown)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if canMoveUp, let index { Button("Move Up") { move(ids, from: index, to: index - 1) } }
            if canMoveDown, let index { Button("Move Down") { move(ids, from: index, to: index + 1) } }
        }
    }

    private func move(_ ids: [String], from index: Int, to destination: Int) {
        var ids = ids
        ids.insert(ids.remove(at: index), at: destination)
        withAnimation { favorites.reorder(ids) }
    }
}

#Preview {
    @Previewable @State var favorites = Favorites(["ko", "en", "ja"])
    FavoritesEditor(
        title: "Favorite Languages", othersTitle: "Other Languages",
        items: ["de", "en", "es", "fr", "it", "ja", "ko", "pt", "ru", "zh"].map(SpokenLanguage.init),
        name: \.name, matches: { $0.matches($1) }, favorites: $favorites
    ) { Text(verbatim: $0.name) }
}
