//
//  ImportedAudioPlayer.swift
//  FlashWhisper
//

import AVFoundation
import Observation

/// Plays one saved recording at a time.
@Observable
final class ImportedAudioPlayer {
    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    private(set) var isPlaying = false
    /// Seconds from the start of the audio.
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// Kept from one file, and one launch, to the next.
    private(set) var rate: Float = {
        let saved = UserDefaults.standard.float(forKey: SettingsKey.playbackRate)
        return ImportedAudioPlayer.rates.contains(saved) ? saved : 1
    }()
    /// Index of the last of `markers` that playback has reached, or `nil`
    /// before the first one. Changes only when playback crosses a marker, so
    /// views that read it are not redrawn on every tick.
    private(set) var activeMarker: Int?
    /// Only the row for this recording should show Pause.
    private(set) var url: URL?
    var isLoaded: Bool { url != nil }

    /// Start times to follow with `activeMarker`, in ascending order.
    @ObservationIgnored var markers: [TimeInterval] = [] {
        didSet { updateActiveMarker() }
    }

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    /// Seeks the player has not finished. While there are any, its reported
    /// time is still the old one and is ignored.
    @ObservationIgnored private var pendingSeeks = 0
    /// Where the last seek went, until playback has got past it. The player
    /// can land a moment short of where it was sent, and reporting that would
    /// show the segment before the one that was asked for.
    @ObservationIgnored private var seekTarget: TimeInterval?
    /// Where playback started by `play(from:until:)` stops by itself.
    @ObservationIgnored private var pauseTime: TimeInterval?

    /// Gets `url` ready to play. Does nothing if it is already loaded.
    /// - Parameter duration: Length of the audio in seconds.
    func load(_ url: URL, duration: TimeInterval) {
        guard url != self.url else { return }
        unload()
        self.url = url
        self.duration = max(duration, 0)

        // Without precise timing the player only estimates where a moment is
        // in an MP3 of varying bit rate: it played sound from up to 6 seconds
        // before the segment it was sent to.
        let item = AVPlayerItem(
            asset: AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        )
        // Keeps the pitch of speech when playing faster or slower.
        item.audioTimePitchAlgorithm = .timeDomain
        let player = AVPlayer(playerItem: item)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 10), queue: .main
        ) { [weak self, weak player] time in
            MainActor.assumeIsolated {
                guard let self, let player, self.player === player else { return }
                self.playerMoved(to: time.seconds)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self, weak player] _ in
            MainActor.assumeIsolated {
                guard let self, let player, self.player === player else { return }
                self.isPlaying = false
                self.setTime(self.duration)
            }
        }
        self.player = player
    }

    /// Stops playback and lets go of the file.
    func unload() {
        player?.pause()
        if let timeObserver {
            player?.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        timeObserver = nil
        endObserver = nil
        player = nil
        url = nil
        pendingSeeks = 0
        seekTarget = nil
        pauseTime = nil
        isPlaying = false
        duration = 0
        setTime(0)
    }

    func play() {
        guard let player, !isPlaying else { return }
        if currentTime >= duration - 0.05 {
            seek(to: 0)
        }
        // Setting a rate other than 0 starts playback.
        player.rate = rate
        isPlaying = true
    }

    func pause() {
        pauseTime = nil
        player?.pause()
        isPlaying = false
    }

    func togglePlayback() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Plays one span of the audio and stops at its end, to give a taste of
    /// it. Anything else the user does with the player lifts the stop.
    func play(from start: TimeInterval, until end: TimeInterval) {
        seek(to: start)
        play()
        pauseTime = end
    }

    func seek(to seconds: TimeInterval) {
        guard let player else { return }
        pauseTime = nil
        let target = min(max(0, seconds), duration)
        setTime(target)
        seekTarget = target
        pendingSeeks += 1
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // A file loaded since then starts its own count.
                guard let self, self.player === player else { return }
                self.pendingSeeks -= 1
            }
        }
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    /// Jumps to the start of the marker at `index` and plays from there.
    func play(fromMarker index: Int) {
        guard markers.indices.contains(index) else { return }
        seek(to: markers[index])
        play()
    }

    /// Jumps to the start of the next marker, if there is one.
    func skipToNextMarker() {
        let next = (activeMarker ?? -1) + 1
        guard markers.indices.contains(next) else { return }
        seek(to: markers[next])
    }

    /// Jumps back to the start of the current marker, or, when already within
    /// its first two seconds, to the one before it, the way a music player's
    /// previous button works.
    func skipToPreviousMarker() {
        guard let activeMarker else {
            seek(to: 0)
            return
        }
        let isNearStart = currentTime - markers[activeMarker] < 2
        seek(to: markers[isNearStart ? max(activeMarker - 1, 0) : activeMarker])
    }

    func setRate(_ rate: Float) {
        self.rate = rate
        UserDefaults.standard.set(rate, forKey: SettingsKey.playbackRate)
        if isPlaying {
            player?.rate = rate
        }
    }

    private func playerMoved(to seconds: TimeInterval) {
        guard let player else { return }
        // Also called when playback starts or stops on its own.
        let playing = player.rate != 0
        if playing != isPlaying {
            isPlaying = playing
        }
        if pendingSeeks == 0, seconds.isFinite {
            var seconds = seconds
            if let seekTarget {
                if seconds < seekTarget, seekTarget - seconds < 0.5 {
                    // Just short of where it was sent: it is there.
                    seconds = seekTarget
                } else {
                    self.seekTarget = nil
                }
            }
            setTime(min(max(0, seconds), duration))
            if let pauseTime, seconds >= pauseTime {
                pause()
            }
        }
    }

    private func setTime(_ seconds: TimeInterval) {
        if seconds != currentTime {
            currentTime = seconds
        }
        updateActiveMarker()
    }

    private func updateActiveMarker() {
        // Number of markers at or before the current time, by binary search.
        var low = 0
        var high = markers.count
        while low < high {
            let middle = (low + high) / 2
            if markers[middle] <= currentTime {
                low = middle + 1
            } else {
                high = middle
            }
        }
        let active = low == 0 ? nil : low - 1
        if active != activeMarker {
            activeMarker = active
        }
    }
}
