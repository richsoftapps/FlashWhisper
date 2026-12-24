//
//  ShortcutStore.swift
//  FlashWhisper
//

import Carbon.HIToolbox
import Foundation
import Observation

/// The shortcut chosen for each action, kept in `UserDefaults`.
@Observable
final class ShortcutStore {
    static let shared = ShortcutStore()

    private(set) var shortcuts: [ShortcutAction: Shortcut] = [:]
    /// The action whose shortcut is being recorded in Settings. Shortcuts do
    /// nothing meanwhile, so one already in use can be pressed again.
    var capturingAction: ShortcutAction?

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // `nil` for an action means the user removed its shortcut, which is
        // not the same as never having changed it.
        let saved = defaults.data(forKey: SettingsKey.shortcuts)
            .flatMap { try? JSONDecoder().decode([String: Shortcut?].self, from: $0) } ?? [:]
        for action in ShortcutAction.allCases {
            if let stored = saved[action.rawValue] {
                shortcuts[action] = stored
            } else if let shortcut = action.defaultShortcut, !saved.values.contains(shortcut) {
                // An action added since may come with a shortcut that the
                // user has already given to another one, which keeps it.
                shortcuts[action] = shortcut
            }
        }
        keepFormerDefault(changed: saved[ShortcutAction.toggleRecording.rawValue] != nil)
    }

    /// ⌥Space used to record from the start. Whoever has been using the app
    /// keeps it; it is only not given to new users any more.
    private func keepFormerDefault(changed: Bool) {
        guard !defaults.bool(forKey: SettingsKey.recordShortcutSettled) else { return }
        defaults.set(true, forKey: SettingsKey.recordShortcutSettled)
        let former = Shortcut.key(keyCode: kVK_Space, modifiers: .option)
        guard defaults.bool(forKey: "hasCompletedOnboarding"), !changed, action(for: former) == nil else { return }
        shortcuts[.toggleRecording] = former
        save()
    }

    func shortcut(for action: ShortcutAction) -> Shortcut? {
        shortcuts[action]
    }

    func action(for shortcut: Shortcut) -> ShortcutAction? {
        ShortcutAction.allCases.first { shortcuts[$0] == shortcut }
    }

    /// Gives the action a shortcut, or none. A shortcut does one thing: it is
    /// taken away from whichever action had it.
    /// - Returns: The action it was taken from, if any.
    @discardableResult
    func set(_ shortcut: Shortcut?, for action: ShortcutAction) -> ShortcutAction? {
        var loser: ShortcutAction?
        if let shortcut, let previous = self.action(for: shortcut), previous != action {
            shortcuts[previous] = nil
            loser = previous
        }
        shortcuts[action] = shortcut
        save()
        return loser
    }

    func restoreDefaults() {
        for action in ShortcutAction.allCases {
            shortcuts[action] = action.defaultShortcut
        }
        defaults.removeObject(forKey: SettingsKey.shortcuts)
    }

    var isDefault: Bool {
        ShortcutAction.allCases.allSatisfy { shortcuts[$0] == $0.defaultShortcut }
    }

    /// The shortcut to show for starting a dictation, and whether it is held
    /// rather than tapped.
    var primary: (shortcut: Shortcut, isHeld: Bool)? {
        if let shortcut = shortcuts[.pushToTalk] { return (shortcut, true) }
        if let shortcut = shortcuts[.mouse] { return (shortcut, false) }
        return nil
    }

    private func save() {
        var saved: [String: Shortcut?] = [:]
        for action in ShortcutAction.allCases {
            saved[action.rawValue] = .some(shortcuts[action])
        }
        defaults.set(try? JSONEncoder().encode(saved), forKey: SettingsKey.shortcuts)
    }
}
