//
//  RecordingSoundControl.swift
//  FlashWhisper
//

import AppKit
import CoreAudio
import SwiftUI

/// What happens to sound the Mac is playing while a recording runs.
enum SoundWhileRecording: String, CaseIterable, Identifiable {
    case keepPlaying
    case pause
    case mute
    case lower

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .keepPlaying: "Keep Playing"
        case .pause: "Pause"
        case .mute: "Mute"
        case .lower: "Lower"
        }
    }

    var symbolName: String {
        switch self {
        case .keepPlaying: "play.circle"
        case .pause: "pause.circle"
        case .mute: "speaker.slash.fill"
        case .lower: "speaker.wave.1.fill"
        }
    }
}

/// Quietens the Mac for the length of a recording, and turns the microphone
/// up, as the Sound settings say. Everything it changes is put back by `end`.
final class RecordingSoundControl {
    /// How much of the volume is left by "Lower".
    private static let loweredShare: Float = 0.2
    /// Muting and lowering wait this long, so the start sound is heard first.
    private static let soundEffectTime: Duration = .milliseconds(220)

    /// What puts each change back, in the order the changes were made.
    private var undo: [() -> Void] = []
    private var pending: Task<Void, Never>?

    /// - Parameter microphone: The device being recorded from.
    func begin(microphone: AudioDeviceID?) {
        end()
        let defaults = UserDefaults.standard

        if defaults.bool(forKey: SettingsKey.boostMicrophoneVolume), let microphone,
           let volume = AudioDevices.volume(of: microphone, .input), volume < 1,
           AudioDevices.setVolume(1, of: microphone, .input) {
            undo.append { AudioDevices.setVolume(volume, of: microphone, .input) }
        }

        let mode = defaults.string(forKey: SettingsKey.soundWhileRecording).flatMap(SoundWhileRecording.init)
            ?? .keepPlaying
        guard mode != .keepPlaying, let output = AudioDevices.defaultDevice(.output) else { return }
        switch mode {
        case .keepPlaying:
            break
        case .pause:
            // The media key toggles, so it is only pressed while something
            // is heard; otherwise it would start the music.
            if AudioDevices.isRunning(output) {
                MediaKey.pressPlayPause()
                undo.append { MediaKey.pressPlayPause() }
            }
        case .mute, .lower:
            pending = Task { [weak self] in
                try? await Task.sleep(for: Self.soundEffectTime)
                guard !Task.isCancelled, let self else { return }
                quieten(output, mute: mode == .mute)
            }
        }
    }

    /// Puts back everything `begin` changed.
    func end() {
        pending?.cancel()
        pending = nil
        undo.reversed().forEach { $0() }
        undo = []
    }

    private func quieten(_ output: AudioDeviceID, mute: Bool) {
        if mute, AudioDevices.isMuted(output, .output) == false, AudioDevices.setMuted(true, output, .output) {
            undo.append { AudioDevices.setMuted(false, output, .output) }
            return
        }
        // Also for a device that cannot be muted: turn it all the way down.
        guard let volume = AudioDevices.volume(of: output, .output), volume > 0,
              AudioDevices.isMuted(output, .output) != true,
              AudioDevices.setVolume(mute ? 0 : volume * Self.loweredShare, of: output, .output) else { return }
        undo.append { AudioDevices.setVolume(volume, of: output, .output) }
    }
}

/// The keyboard's media keys, pressed for the user.
enum MediaKey {
    /// Presses Play/Pause, which goes to whichever app is playing.
    static func pressPlayPause() {
        let playKey = 16 // NX_KEYTYPE_PLAY
        for isDown in [true, false] {
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: isDown ? 0xA00 : 0xB00),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: (playKey << 16) | ((isDown ? 0xA : 0xB) << 8),
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
