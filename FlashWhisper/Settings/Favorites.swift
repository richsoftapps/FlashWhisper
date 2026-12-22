//
//  Favorites.swift
//  FlashWhisper
//

import Foundation

/// The models or languages the user has starred, by their ids and in the
/// user's order. Menus show them first.
///
/// Stored as one JSON string, so that `@AppStorage` keeps every view that
/// shows them up to date. An id stays when its model is deleted or the model
/// in use does not know the language, and counts again once it is back.
nonisolated struct Favorites: RawRepresentable, Equatable, Sendable {
    /// Each one once.
    private(set) var ids: [String] = []

    init(_ ids: [String] = []) {
        var seen = Set<String>()
        self.ids = ids.filter { seen.insert($0).inserted }
    }

    init?(rawValue: String) {
        guard let ids = try? JSONDecoder().decode([String].self, from: Data(rawValue.utf8)) else { return nil }
        self.init(ids)
    }

    var rawValue: String {
        let data = try? JSONEncoder().encode(ids)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Whether `id` is starred. A new star goes to the end.
    subscript(id: String) -> Bool {
        get { ids.contains(id) }
        set {
            if !newValue {
                ids.removeAll { $0 == id }
            } else if !ids.contains(id) {
                ids.append(id)
            }
        }
    }

    /// Puts the starred ids in `shown` in that order. Others, which a list
    /// leaves out because they cannot be used right now, keep their places.
    mutating func reorder(_ shown: [String]) {
        var next = shown.filter(ids.contains).makeIterator()
        let moving = Set(shown)
        ids = ids.map { moving.contains($0) ? next.next() ?? $0 : $0 }
    }

    /// Takes the starred items out of `items`, in the user's order. The rest
    /// keep the order they had.
    func split<Item>(_ items: [Item], id: (Item) -> String) -> (favorites: [Item], others: [Item]) {
        let starred = ids.compactMap { favorite in items.first { id($0) == favorite } }
        return (starred, items.filter { !ids.contains(id($0)) })
    }
}
