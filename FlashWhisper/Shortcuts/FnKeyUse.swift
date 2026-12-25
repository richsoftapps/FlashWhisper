//
//  FnKeyUse.swift
//  FlashWhisper
//

import SwiftUI

/// What macOS itself does when the fn (🌐) key is pressed, as chosen in its
/// Keyboard settings. It does so even while the key is a shortcut here: see
/// `ShortcutMonitor`.
enum FnKeyUse: Int {
    case nothing = 0
    case inputSource = 1
    case emoji = 2
    case dictation = 3
    /// Never chosen, so it is whatever this Mac came with.
    case unknown = -1

    static var current: FnKeyUse {
        let domain = "com.apple.HIToolbox" as CFString
        // Read afresh: it is another process that changes it.
        CFPreferencesAppSynchronize(domain)
        let value = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, domain) as? Int
        return value.flatMap(FnKeyUse.init(rawValue:)) ?? .unknown
    }

    /// Whether macOS is sure to do something of its own with the key.
    var isKnownConflict: Bool { self != .nothing && self != .unknown }

    var warning: LocalizedStringKey {
        switch self {
        case .inputSource: "The fn key also changes the input source"
        case .emoji: "The fn key also opens Emoji & Symbols"
        case .dictation: "The fn key also starts Apple's Dictation"
        case .nothing, .unknown: "macOS may also act on the fn key"
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
}

extension ShortcutStore {
    /// Whether fn on its own is the shortcut of anything.
    var usesFnKey: Bool { action(for: .modifier(keyCode: Shortcut.fnKeyCode)) != nil }

    /// Whether macOS does something of its own when push-to-talk is tapped,
    /// like changing the input source. A tap is then meant for that.
    var tapBelongsToSystem: Bool {
        shortcut(for: .pushToTalk) == .modifier(keyCode: Shortcut.fnKeyCode) && FnKeyUse.current.isKnownConflict
    }

    /// Whether a tap of push-to-talk starts a dictation that goes on by itself.
    var tapsToDictate: Bool {
        (UserDefaults.standard.object(forKey: SettingsKey.tapsToDictate) as? Bool ?? SettingsDefault.tapsToDictate)
            && !tapBelongsToSystem
    }
}
