//
//  MeetingRecorder.swift
//  FlashWhisper
//

import AVFoundation
import CoreAudio

/// Records one meeting, or with the microphone alone anything else: the microphone and the Mac's sound, each to its own
/// file in a folder of its own, as it happens.
///
/// Nothing is held in memory, so a meeting can be any length, and a folder
/// left behind by a crash or a quit still has all that was said up to then.
/// `MeetingRecorder.finish` turns a folder into the one file that is kept.
nonisolated final class MeetingRecorder: @unchecked Sendable {
    /// What is known about a recording before it is finished. Saved in its
    /// folder, for the case that the app is not there to finish it.
    struct Info: Codable, Sendable {
        var startedAt: Date
        /// Seconds by which the microphone's track starts after the Mac's.
        var microphoneDelay: TimeInterval = 0
        /// `false` for a recording made outside Meetings. Missing in folders
        /// from before there were any, which are all meetings.
        var isMeeting: Bool?
        var bookmarks: [TranscriptBookmark]?
        var discardAudio: Bool?
        /// What the recording is called, once it has ended.
        var title: String?
    }

    struct Finished: Sendable {
        let audio: URL
        var info: Info
        let mix: MeetingMixer.Mix
    }

    enum RecorderError: LocalizedError {
        case noMicrophone
        case nothingRecorded

        var errorDescription: String? {
            switch self {
            case .noMicrophone: String(localized: "No microphone is available.")
            case .nothingRecorded: String(localized: "Nothing was recorded.")
            }
        }
    }

    let folder: URL
    /// Whether the Mac's sound is being recorded too, and not just the microphone.
    private(set) var recordsSystemAudio = false

    private var engine: AVAudioEngine?
    private let tap = SystemAudioTap()
    private var microphone: AudioDeviceID?
    private var onLevel: (@Sendable (Float, Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var outputListener: AudioObjectPropertyListenerBlock?
    // Guards everything below: the two sides arrive on threads of their own.
    private let lock = NSLock()
    private var microphoneWriter: MeetingTrackWriter?
    private var systemWriter: MeetingTrackWriter?
    private var info: Info
    private var isPaused = false
    private var hasSavedDelay = false

    init(startedAt: Date = .now, isMeeting: Bool = true, discardAudio: Bool = false) throws {
        folder = Self.directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        info = Info(startedAt: startedAt, isMeeting: isMeeting, discardAudio: discardAudio)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try save(info)
    }

    /// Starts recording.
    /// - Parameters:
    ///   - microphone: The microphone to record from, or `nil` for the system's.
    ///   - includesSystemAudio: Whether to record the Mac's sound as well. If
    ///     that fails, the microphone is recorded alone: see `recordsSystemAudio`.
    ///   - onLevel: Called on an audio thread with the RMS level of each side
    ///     as it arrives: the microphone's if the flag is `true`.
    ///   - onSamples: Called on an audio thread with the audio of each side
    ///     as it is written, in `MeetingAudio.format`. The samples are only
    ///     valid during the call.
    func start(
        microphone: AudioDeviceID?, includesSystemAudio: Bool,
        onLevel: @escaping @Sendable (Float, Bool) -> Void,
        onSamples: (@Sendable (UnsafeBufferPointer<Float>, Bool) -> Void)? = nil
    ) throws {
        self.microphone = microphone
        self.onLevel = onLevel
        let microphoneWriter = try MeetingTrackWriter(url: folder.appending(path: Self.microphoneFile))
        microphoneWriter.onSamples = onSamples.map { onSamples in { onSamples($0, true) } }
        lock.withLock { self.microphoneWriter = microphoneWriter }
        try startMicrophone()
        // A microphone that is unplugged, or AirPods that connect, stop the
        // engine. It is started again on what is there then.
        observers.append(NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] notification in
            // Choosing the device announces a change too, while the engine
            // carries on. Only one that stopped it calls for a new start.
            guard let self, let engine = self.engine, notification.object as AnyObject? === engine,
                  !engine.isRunning else { return }
            try? self.startMicrophone()
        })

        guard includesSystemAudio else { return }
        do {
            let systemWriter = try MeetingTrackWriter(url: folder.appending(path: Self.systemFile))
            systemWriter.onSamples = onSamples.map { onSamples in { onSamples($0, false) } }
            lock.withLock { self.systemWriter = systemWriter }
            try startTap()
            recordsSystemAudio = true
            // The tap is read on the clock of the output device, so it is
            // made again when the Mac starts playing through another one.
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                try? self?.startTap()
            }
            outputListener = listener
            var address = Self.defaultOutputAddress
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        } catch {
            // The meeting is still worth having with one side of it.
            lock.withLock { self.systemWriter = nil }
        }
    }

    private func startMicrophone() throws {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        // The chosen microphone if it is still there, or else the system's.
        if let microphone, AudioDevices.name(of: microphone) != nil {
            // Before the format is read: it is the device's.
            try? input.auAudioUnit.setDeviceID(microphone)
        }
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            self.engine = nil
            throw RecorderError.noMicrophone
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
            let hostTime = time.isHostTimeValid ? time.hostTime : mach_absolute_time()
            self?.write(buffer, at: hostTime, isMicrophone: true)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            self.engine = nil
            throw error
        }
        self.engine = engine
    }

    private func startTap() throws {
        try tap.start { [weak self] buffer, hostTime in
            self?.write(buffer, at: hostTime, isMicrophone: false)
        }
    }

    private static let defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// While paused nothing is written, on either side, so the two stay in step.
    func setPaused(_ paused: Bool) {
        lock.withLock {
            isPaused = paused
            if !paused {
                microphoneWriter?.resumeTimeline()
                systemWriter?.resumeTimeline()
            }
        }
    }

    /// Stops recording and closes the files. The folder is then ready for `finish`.
    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let outputListener {
            var address = Self.defaultOutputAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, outputListener)
        }
        outputListener = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        tap.stop()
        lock.withLock {
            microphoneWriter = nil
            systemWriter = nil
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer, at hostTime: UInt64, isMicrophone: Bool) {
        let level: Float? = lock.withLock {
            guard !isPaused, let writer = isMicrophone ? microphoneWriter : systemWriter else { return nil }
            let level = writer.append(buffer, hostTime: hostTime)
            saveDelayIfKnown()
            return level
        }
        onLevel?(level ?? 0, isMicrophone)
    }

    /// Notes how far apart the two tracks start, once both have. Call with the lock held.
    private func saveDelayIfKnown() {
        guard !hasSavedDelay, let microphone = microphoneWriter?.startHostTime,
              let system = systemWriter?.startHostTime else { return }
        hasSavedDelay = true
        info.microphoneDelay = microphone >= system
            ? HostClock.seconds(microphone - system) : -HostClock.seconds(system - microphone)
        try? save(info)
    }

    func updateBookmarks(_ marks: [TranscriptBookmark]) throws {
        try lock.withLock {
            info.bookmarks = marks
            try save(info)
        }
    }

    private func save(_ info: Info) throws {
        try JSONEncoder().encode(info).write(to: folder.appending(path: Self.infoFile), options: .atomic)
    }

}

// MARK: - Folders

nonisolated extension MeetingRecorder {
    private static let microphoneFile = "microphone.caf"
    private static let systemFile = "system.caf"
    private static let infoFile = "info.json"
    private static let finishedFile = "meeting.m4a"
    private static let speakingFile = "speaking.bin"

    /// Where recordings are kept until they are finished and imported.
    static var directory: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "FlashWhisper", directoryHint: .isDirectory)
            .appending(path: "Recordings", directoryHint: .isDirectory)
    }

    /// Every recording that was not finished or not imported yet, oldest first.
    static func pendingFolders() -> [URL] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles
        )) ?? []
        return folders
            .filter { $0.hasDirectoryPath }
            .sorted { creationDate(of: $0) < creationDate(of: $1) }
    }

    private static func creationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    /// Mixes the tracks in `folder` into the file that is kept. Does the work
    /// only once: a folder finished earlier gives the same result again.
    @concurrent
    static func finish(_ folder: URL) async throws -> Finished {
        let decoder = JSONDecoder()
        let info = (try? decoder.decode(Info.self, from: Data(contentsOf: folder.appending(path: infoFile))))
            ?? Info(startedAt: creationDate(of: folder))
        let audio = folder.appending(path: finishedFile)
        let speakingURL = folder.appending(path: speakingFile)
        if let speaking = try? Data(contentsOf: speakingURL), let file = try? AVAudioFile(forReading: audio), file.length > 0 {
            let duration = Double(file.length) / file.fileFormat.sampleRate
            return Finished(audio: audio, info: info, mix: .init(duration: duration, speaking: speaking))
        }

        let partial = folder.appending(path: "mixing.m4a")
        try? FileManager.default.removeItem(at: partial)
        try? FileManager.default.removeItem(at: audio)
        let mix: MeetingMixer.Mix
        do {
            mix = try await MeetingMixer.mix(
                microphone: existing(folder.appending(path: microphoneFile)),
                system: existing(folder.appending(path: systemFile)),
                microphoneDelay: info.microphoneDelay,
                to: partial
            )
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error is CancellationError ? error : RecorderError.nothingRecorded
        }
        guard mix.duration >= 1 else {
            try? FileManager.default.removeItem(at: partial)
            throw RecorderError.nothingRecorded
        }
        try FileManager.default.moveItem(at: partial, to: audio)
        // Last: its presence says that the audio beside it is whole.
        try mix.speaking.write(to: speakingURL, options: .atomic)
        return Finished(audio: audio, info: info, mix: mix)
    }

    /// Notes what the recording in `folder` is called, for the case that it is
    /// only transcribed at the next launch.
    static func setTitle(_ title: String, in folder: URL) {
        let url = folder.appending(path: infoFile)
        guard var info = try? JSONDecoder().decode(Info.self, from: Data(contentsOf: url)) else { return }
        info.title = title
        try? JSONEncoder().encode(info).write(to: url, options: .atomic)
    }

    static func discard(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func existing(_ url: URL) -> URL? {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }
}
