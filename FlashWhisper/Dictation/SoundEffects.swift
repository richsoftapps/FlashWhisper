//
//  SoundEffects.swift
//  FlashWhisper
//

import AVFoundation
import SwiftUI

/// Which sounds mark the start and end of a recording.
enum SoundEffectStyle: String, CaseIterable, Identifiable {
    case simple
    case classic
    case mechanical
    case off

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .simple: "Simple"
        case .classic: "Classic"
        case .mechanical: "Mechanical"
        case .off: "Off"
        }
    }
}

/// Plays the short sounds that say a recording has started or ended.
///
/// The sounds are made here rather than shipped as files: each is a fraction
/// of a second of sine tones or a click.
final class SoundEffects {
    enum Event: Hashable {
        case start
        case stop
    }

    static let shared = SoundEffects()

    private struct Key: Hashable {
        let style: SoundEffectStyle
        let event: Event
    }

    private var players: [Key: AVAudioPlayer] = [:]

    /// Plays the sound for `event` in the style and at the volume from Settings.
    func play(_ event: Event) {
        let defaults = UserDefaults.standard
        let style = defaults.string(forKey: SettingsKey.soundEffectStyle).flatMap(SoundEffectStyle.init) ?? .simple
        play(event, style: style)
    }

    func play(_ event: Event, style: SoundEffectStyle) {
        guard style != .off else { return }
        let volume = UserDefaults.standard.object(forKey: SettingsKey.soundEffectVolume) as? Double
            ?? SettingsDefault.soundEffectVolume
        guard volume > 0, let player = player(for: Key(style: style, event: event)) else { return }
        player.volume = Float(volume)
        player.currentTime = 0
        player.play()
    }

    private func player(for key: Key) -> AVAudioPlayer? {
        if let player = players[key] { return player }
        guard let player = try? AVAudioPlayer(data: Self.wave(Self.samples(for: key.style, key.event))) else {
            return nil
        }
        player.prepareToPlay()
        players[key] = player
        return player
    }

    // MARK: Making the sounds

    private static let sampleRate = 44_100.0

    private static func samples(for style: SoundEffectStyle, _ event: Event) -> [Float] {
        switch (style, event) {
        case (.simple, .start): tone(880, seconds: 0.11)
        case (.simple, .stop): tone(587, seconds: 0.11)
        // Two notes: up to begin, down to end.
        case (.classic, .start): tone(659, seconds: 0.09) + tone(988, seconds: 0.14)
        case (.classic, .stop): tone(988, seconds: 0.09) + tone(659, seconds: 0.14)
        // A key going down, and coming back up a little lighter.
        case (.mechanical, .start): click(body: 150, seconds: 0.05, loudness: 1)
        case (.mechanical, .stop): click(body: 210, seconds: 0.04, loudness: 0.7)
        case (.off, _): []
        }
    }

    /// A sine tone that starts at once and dies away.
    private static func tone(_ frequency: Double, seconds: Double) -> [Float] {
        let count = Int(seconds * sampleRate)
        return (0..<count).map { index in
            let time = Double(index) / sampleRate
            let attack = min(1, time / 0.004)
            let decay = exp(-time / (seconds * 0.35))
            return Float(sin(2 * .pi * frequency * time) * attack * decay * 0.5)
        }
    }

    /// A burst of noise over a short low thump, like a key switch.
    private static func click(body frequency: Double, seconds: Double, loudness: Double) -> [Float] {
        let count = Int(seconds * sampleRate)
        // The same numbers every time, so the click always sounds the same.
        var state: UInt32 = 0x2545_F491
        return (0..<count).map { index in
            let time = Double(index) / sampleRate
            state = state &* 1_664_525 &+ 1_013_904_223
            let noise = Double(state >> 8) / Double(1 << 24) * 2 - 1
            let snap = noise * exp(-time / 0.003) * 0.6
            let thump = sin(2 * .pi * frequency * time) * exp(-time / (seconds * 0.3)) * 0.6
            return Float((snap + thump) * loudness)
        }
    }

    /// Mono 16-bit samples as a WAV file in memory.
    private static func wave(_ samples: [Float]) -> Data {
        let dataSize = UInt32(samples.count * 2)
        var data = Data()
        func append<Value>(_ value: Value) {
            withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + dataSize).littleEndian)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian)
        append(UInt16(1).littleEndian)
        append(UInt32(sampleRate).littleEndian)
        append(UInt32(sampleRate * 2).littleEndian)
        append(UInt16(2).littleEndian)
        append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8))
        append(dataSize.littleEndian)
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * Float(Int16.max)).littleEndian)
        }
        return data
    }
}
