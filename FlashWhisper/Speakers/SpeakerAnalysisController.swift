//
//  SpeakerAnalysisController.swift
//  FlashWhisper
//

import Foundation
import Observation
import SwiftData

/// A saved recording with timed text that speakers can be assigned to.
protocol SpeakerRecording: PersistentModel {
    var speakerAudioURL: URL? { get }
    var segments: [Transcript.Segment] { get set }
    var speakerNames: [Int: String] { get set }
}

extension ImportedFile: SpeakerRecording {
    var speakerAudioURL: URL? { ImportedAudioStore.url(forFileNamed: audioFileName) }
}

extension Dictation: SpeakerRecording {
    var speakerAudioURL: URL? { DictationAudioStore.url(forFileNamed: audioFileName) }
}

/// Works out who said what in dictations and imported files.
@Observable
final class SpeakerAnalysisController {
    enum Phase: Equatable {
        /// Fetching the speaker model, which happens once.
        case downloadingModel(Double)
        /// Only shown when loading takes long enough to be worth a word:
        /// the first time, while Core ML makes the model ready for this Mac.
        case loadingModel
        case analyzing(Double)
        case failed(String)

        var isRunning: Bool {
            if case .failed = self { return false }
            return true
        }
    }

    private var phases: [PersistentIdentifier: Phase] = [:]
    @ObservationIgnored private var tasks: [PersistentIdentifier: Task<Void, Never>] = [:]
    /// Analyses still waiting for the speaker model.
    @ObservationIgnored private var preparing: Set<PersistentIdentifier> = []
    @ObservationIgnored private let turns = AnalysisTurns()

    /// How long the model may take to load before the window says so. Once
    /// Core ML has it in its cache it loads in a tenth of a second, and
    /// when it is already in memory in no time at all.
    private static let loadingNoticeDelay: Duration = .seconds(1)

    func phase(for recording: some SpeakerRecording) -> Phase? {
        phases[recording.persistentModelID]
    }

    /// Called once the complete transcript has been saved.
    func analyzeIfEnabled(_ recording: some SpeakerRecording) {
        guard UserDefaults.standard.bool(forKey: SettingsKey.identifySpeakersOnImport),
              !recording.segments.isEmpty, recording.speakerAudioURL != nil else { return }
        analyze(recording)
    }

    /// Manual analysis and retries work even when automatic analysis is off.
    func analyze(_ recording: some SpeakerRecording) {
        let id = recording.persistentModelID
        guard tasks[id] == nil else { return }
        let segments = recording.segments
        guard !segments.isEmpty, let audioURL = recording.speakerAudioURL else {
            (recording as? ImportedFile)?.discardProcessedAudio()
            phases[id] = .failed(String(localized: "This file has no audio or no timed transcript to work with."))
            return
        }

        phases[id] = .analyzing(0)
        preparing.insert(id)
        let turn = UUID()
        tasks[id] = Task { [weak self, turns] in
            // Says that the model is loading, but only if it really takes a while.
            let slowLoad = Task { [weak self] in
                try await Task.sleep(for: Self.loadingNoticeDelay)
                self?.advance(id, to: .loadingModel)
            }
            defer {
                turns.end(turn)
                slowLoad.cancel()
                self?.preparing.remove(id)
            }
            do {
                // The audio is read while the model gets ready, but only by
                // the analysis whose turn it is: decoded audio takes 230 MB
                // an hour, too much to hold for every file waiting in line.
                async let decoded = Self.samples(from: audioURL, in: turns, turn: turn)
                try await SpeakerDiarizer.shared.prepare { [weak self] fraction in
                    Task { @MainActor [weak self] in self?.advance(id, to: .downloadingModel(fraction)) }
                }
                slowLoad.cancel()
                self?.preparing.remove(id)
                try Task.checkCancellation()
                self?.phases[id] = .analyzing(0)
                let samples = try await decoded
                try Task.checkCancellation()
                let timeline = try await SpeakerDiarizer.shared.timeline(of: samples) { [weak self] fraction in
                    Task { @MainActor [weak self] in self?.advance(id, to: .analyzing(fraction)) }
                }
                try Task.checkCancellation()
                guard let context = recording.modelContext, !recording.isDeleted else { throw CancellationError() }
                // Names belong to the old numbering.
                recording.speakerNames = [:]
                recording.segments = timeline.assigningSpeakers(to: segments)
                // In a recorded meeting it is known which voice came in
                // through the microphone.
                if let file = recording as? ImportedFile,
                   let speaking = ImportedAudioStore.speaking(forFileNamed: file.audioFileName),
                   let user = MeetingSpeaking.user(in: recording.segments, speaking: speaking) {
                    recording.speakerNames[user] = String(localized: "Me")
                }
                try context.save()
                self?.phases[id] = nil
            } catch is CancellationError {
                self?.phases[id] = nil
            } catch {
                ErrorLog.record(error, in: "Speaker identification")
                self?.phases[id] = .failed(error.localizedDescription)
            }
            self?.tasks[id] = nil
            if !Task.isCancelled { (recording as? ImportedFile)?.discardProcessedAudio() }
        }
    }

    private static func samples(from url: URL, in turns: AnalysisTurns, turn: UUID) async throws -> [Float] {
        try await turns.wait(turn)
        return try await AudioFileDecoder.samples(from: url)
    }

    func waitForResult(_ recording: some SpeakerRecording) async {
        await tasks[recording.persistentModelID]?.value
    }

    /// Stops an analysis, or clears a failed one.
    func cancel(_ recording: some SpeakerRecording) {
        let id = recording.persistentModelID
        tasks[id]?.cancel()
        if tasks[id] == nil {
            phases[id] = nil
        }
    }

    /// Applies a progress report, which can arrive late or out of order.
    private func advance(_ id: PersistentIdentifier, to phase: Phase) {
        guard tasks[id] != nil, let current = phases[id] else { return }
        switch (current, phase) {
        case (.analyzing, .loadingModel) where preparing.contains(id):
            phases[id] = phase
        case (.analyzing, .downloadingModel) where preparing.contains(id):
            phases[id] = phase
        case (.loadingModel, .downloadingModel) where preparing.contains(id):
            phases[id] = phase
        case (.downloadingModel(let old), .downloadingModel(let new)) where new > old:
            phases[id] = phase
        case (.analyzing(let old), .analyzing(let new)) where new > old:
            phases[id] = phase
        default:
            break
        }
    }
}

/// Lets one analysis at a time hold decoded audio, first come, first served.
private final class AnalysisTurns {
    private var current: UUID?
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []

    /// Returns once it is the turn of `id`, or throws as soon as the calling
    /// task is cancelled. Call `end` afterwards either way.
    func wait(_ id: UUID) async throws {
        try Task.checkCancellation()
        if current == nil {
            current = id
            return
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiting.append((id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { @MainActor in self.leave(id) }
        }
    }

    /// Passes the turn on. Does nothing if `id` does not have it.
    func end(_ id: UUID) {
        guard current == id else { return }
        guard !waiting.isEmpty else {
            current = nil
            return
        }
        let next = waiting.removeFirst()
        current = next.id
        next.continuation.resume()
    }

    private func leave(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
