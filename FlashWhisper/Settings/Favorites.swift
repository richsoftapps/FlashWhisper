//
//  Favorites.swift
//  FlashWhisper
//

import Foundation

/// The models or languages the user has starred, by their ids. Menus show
/// them first.
///
/// Stored as one JSON string, so that `@AppStorage` keeps every view that
/// shows them up to date. An id stays when its model is deleted or the model
/// in use does not know the language, and counts again once it is back.
nonisolated struct Favorites: RawRepresentable, Equatable, Sendable {
    private(set) var ids: Set<String> = []

    init(_ ids: Set<String> = []) {
        self.ids = ids
    }

    init?(rawValue: String) {
        guard let ids = try? JSONDecoder().decode(Set<String>.self, from: Data(rawValue.utf8)) else { return nil }
        self.ids = ids
    }

    var rawValue: String {
        let data = try? JSONEncoder().encode(ids.sorted())
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Whether `id` is starred.
    subscript(id: String) -> Bool {
        get { ids.contains(id) }
        set {
            if newValue { ids.insert(id) } else { ids.remove(id) }
        }
    }

    /// Takes the starred items out of `items`, both in the order they had.
    func split<Item>(_ items: [Item], id: (Item) -> String) -> (favorites: [Item], others: [Item]) {
        (items.filter { ids.contains(id($0)) }, items.filter { !ids.contains(id($0)) })
    }
}
