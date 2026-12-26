//
//  MeetingController.swift
//  FlashWhisper
//

import AppKit
import AVFoundation
import CoreAudio
import Observation
import SwiftData

/// Records meetings and hands each one, when it ends, to the importer, which
/// transcribes it like any other file.
@Observable
final class MeetingController {
    enum Phase: Equatable {
        case idle
        /// Asking for access and opening the devices.
        case starting
        case recording
        /// Putting the recording together after it ended.
        case saving
    }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onPhaseChange() } }
    }
    private(set) var isPaused = false
    /// Whether the Mac's sound is part of the recording under way.
    private(set) var recordsSystemAudio = false
    /// What the user calls the meeting under way. Empty for the date and time.
    var title = ""
    private(set) var bookmarks: [TranscriptBookmark] = []

    func bookmark(_ kind: TranscriptBookmark.Kind = .bookmark) {
        guard isRecording, !isPaused else { return }
        save(bookmarks + [TranscriptBookmark(time: elapsed(), kind: kind)])
    }

    /// The note being written. It belongs to the moment its first letter was typed.
    var noteDraft = "" {
        didSet { if oldValue.isEmpty, !noteDraft.isEmpty { noteTime = elapsed() } }
    }
    @ObservationIgnored private var noteTime: TimeInterval = 0

    /// Keeps the note being written, if there is one.
    func addNote() {
        let note = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRecording, !note.isEmpty else { return }
        save(bookmarks + [TranscriptBookmark(time: noteTime, note: note)])
        noteDraft = ""
    }

    func setNote(_ note: String, of id: TranscriptBookmark.ID) {
        var marks = bookmarks
        guard let index = marks.firstIndex(where: { $0.id == id }), marks[index].note != note else { return }
        marks[index].note = note
        save(marks)
    }

    func removeBookmark(_ id: TranscriptBookmark.ID) {
        save(bookmarks.filter { $0.id != id })
    }

    /// Writes them next to the recording at once, for if the app quits.
    private func save(_ marks: [TranscriptBookmark]) {
        let marks = marks.sorted { $0.time < $1.time }
        do {
            try recorder?.updateBookmarks(marks)
        } catch {
            ErrorLog.record(error, in: "Meeting")
        }
        // They are still saved with the meeting when it ends as usual.
        bookmarks = marks
    }
    /// The last few seconds of the meeting, oldest first, for a waveform.
    private(set) var history: [Moment] = []
    /// What has been said so far in the meeting under way, oldest first.
    private(set) var liveLines: [LiveLine] = []
    /// The unfinished phrase. A longer reading replaces it in place.
    private(set) var liveDraft: LiveLine?
    /// Whether the meeting under way is transcribed as it goes.
    private(set) var isLiveTranscriptOn = false
    /// The call another app is in right now, if any.
    private(set) var activeCall: MeetingCallDetector.Call?
    /// Why the last recording could not be started or saved.
    private(set) var errorMessage: String?
    /// Whether that was on starting, which can be tried again.
    private(set) var failedToStart = false

    func dismissError() {
        errorMessage = nil
        failedToStart = false
    }

    /// How loud the two sides were over a tenth of a second, from 0 to 1.
    struct Moment: Equatable {
        var microphone: Float
        var system: Float
    }

    /// A stretch of talk by one side, transcribed while the meeting runs.
    struct LiveLine: Identifiable, Equatable {
        let id: Int
        /// Seconds into the recording.
        let start: TimeInterval
        let isUser: Bool
        var text: String

        /// Adds what was said next. The same side going on is one paragraph,
        /// up to a point, and unless the user noted something in between.
        static func append(_ next: LiveLine, to lines: inout [LiveLine], notedAt times: [TimeInterval]) {
            if let last = lines.last, last.isUser == next.isUser, last.text.count < 280,
               !times.contains(where: { last.start <= $0 && $0 < next.start }) {
                lines[lines.count - 1].text += " " + next.text
            } else {
                lines.append(next)
            }
        }
    }

    /// How many moments `history` keeps.
    static let historyLength = 56

    @ObservationIgnored var onPhaseChange: () -> Void = {}
    /// Called with the id of its import job when a meeting has been recorded,
    /// wherever it was ended from.
    @ObservationIgnored var onEnded: (FileImportController.Job.ID) -> Void = { _ in }

    @ObservationIgnored private let importer: FileImportController
    @ObservationIgnored private let peaks = Peaks()
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var recorder: MeetingRecorder?
    @ObservationIgnored private var startedAt = Date.now
    /// Time spent paused, and when the pause under way began.
    @ObservationIgnored private var pausedSeconds: TimeInterval = 0
    @ObservationIgnored private var pausedSince: Date?

    @ObservationIgnored private let calendar: MeetingCalendar
    /// Meetings in the calendar that have been announced.
    @ObservationIgnored private var announcedEvents: Set<MeetingEvent.ID> = []
    @ObservationIgnored private let speechModels: SpeechModelManager
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let live = LiveAudio()
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private let prompt = MeetingPromptPanel()
    @ObservationIgnored private var detectionTask: Task<Void, Never>?
    /// The call seen at the last look, and for how many looks in a row.
    @ObservationIgnored private var seenCall: (call: MeetingCallDetector.Call?, count: Int) = (nil, 0)
    /// The call the user did not want recorded. Not offered again while it lasts.
    @ObservationIgnored private var declinedCall: MeetingCallDetector.Call?
    /// The call the recording under way is of, and whether it was started for it unasked.
    @ObservationIgnored private var recordedCall: MeetingCallDetector.Call?
    @ObservationIgnored private(set) var startedAutomatically = false
    @ObservationIgnored private var promptTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var silence = MeetingSilence()
    /// The user has been told that the recording is about to end by itself.
    @ObservationIgnored private var endsForSilence = false

    init(
        importer: FileImportController, speechModels: SpeechModelManager, calendar: MeetingCalendar,
        modelContainer: ModelContainer
    ) {
        self.importer = importer
        self.calendar = calendar
        self.speechModels = speechModels
        self.modelContainer = modelContainer
        detectionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await self?.lookForCall()
                self?.announceNextEvent()
            }
        }
    }

    var isRecording: Bool { phase == .recording }
    /// Whether there is a meeting to show: one being recorded or just ended.
    var isUnderWay: Bool { phase == .recording || phase == .saving }

    /// How long the meeting has been recorded for, pauses left out.
    func elapsed(at date: Date = .now) -> TimeInterval {
        guard phase == .recording else { return 0 }
        let paused = pausedSeconds + (pausedSince.map { date.timeIntervalSince($0) } ?? 0)
        return max(date.timeIntervalSince(startedAt) - paused, 0)
    }

    // MARK: Recording

    /// Opens the meeting in its own app and records it.
    func joinAndRecord(_ event: MeetingEvent) async {
        guard phase == .idle else { return }
        if let link = event.link { MeetingCalendar.join(link) }
        await startFromPanel(for: event)
    }

    /// - Parameter event: The meeting in the calendar that is recorded. Without
    ///   one, the meeting that is on now, if any.
    func start(for event: MeetingEvent? = nil) async {
        guard phase == .idle else { return }
        phase = .starting
        // One that was offered is answered by this, wherever it was started.
        hidePrompt()
        dismissError()

        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard MicrophoneAccess.isGranted else {
            // Recording can be started from the meeting prompt, with the
            // main window and its notice out of sight.
            reset()
            MicrophoneAccess.recover()
            return
        }
        if SystemAudioPermission.status == .notDetermined, SystemAudioPermission.isAvailable {
            _ = await SystemAudioPermission.request()
        }
        // Where the state cannot be read, starting the tap is what asks.
        let includesSystemAudio = SystemAudioPermission.status == .granted || !SystemAudioPermission.isAvailable

        let chosen = UserDefaults.standard.string(forKey: SettingsKey.microphoneUID) ?? ""
        let microphone = AudioDevices.device(withUID: chosen) ?? AudioDevices.defaultDevice(.input)
        do {
            let recorder = try MeetingRecorder(discardAudio: UserDefaults.standard.bool(forKey: SettingsKey.discardMeetingAudio))
            do {
                // The Mac's sound arrives a hundred times a second. The
                // loudest of it is picked up from here ten times a second.
                let showsLive = UserDefaults.standard.object(forKey: SettingsKey.meetingLiveTranscript) as? Bool
                    ?? SettingsDefault.meetingLiveTranscript
                isLiveTranscriptOn = showsLive && speechModels.selectedModel != nil
                let live = isLiveTranscriptOn ? live : nil
                live?.reset()
                try recorder.start(
                    microphone: microphone, includesSystemAudio: includesSystemAudio,
                    onLevel: { [peaks] level, isMicrophone in
                        peaks.note(level, isMicrophone: isMicrophone)
                    },
                    // Runs on the audio threads, so it must not belong to the main actor.
                    onSamples: live.map { live in
                        { @Sendable samples, isMicrophone in live.append(samples, isMicrophone: isMicrophone) }
                    }
                )
                live?.start(hasSystemAudio: recorder.recordsSystemAudio)
            } catch {
                recorder.stop()
                MeetingRecorder.discard(recorder.folder)
                throw error
            }
            self.recorder = recorder
            recordsSystemAudio = recorder.recordsSystemAudio
            startedAt = .now
            pausedSeconds = 0
            pausedSince = nil
            isPaused = false
            title = (event ?? calendar.event(for: activeCall))?.title ?? ""
            history = []
            liveLines = []
            silence = MeetingSilence()
            recordedCall = activeCall
            phase = .recording
            if isLiveTranscriptOn {
                liveTask = Task { [weak self] in await self?.transcribeLive() }
            }
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    self?.updateMeters()
                }
            }
        } catch {
            ErrorLog.record(error, in: "Meeting")
            fail(error.localizedDescription)
        }
    }

    func setPaused(_ paused: Bool) {
        guard phase == .recording, paused != isPaused else { return }
        recorder?.setPaused(paused)
        if paused {
            pausedSince = .now
        } else if let pausedSince {
            pausedSeconds += Date.now.timeIntervalSince(pausedSince)
            self.pausedSince = nil
        }
        isPaused = paused
    }

    /// Ends the recording and queues it for transcription.
    /// - Returns: The id of its import job, to show it, or `nil` if there was
    ///   nothing to keep.
    @discardableResult
    func stop() async -> FileImportController.Job.ID? {
        guard phase == .recording, let recorder else { return nil }
        addNote()
        let marks = bookmarks
        phase = .saving
        self.recorder = nil
        recorder.stop()
        defer { reset() }
        do {
            var finished = try await MeetingRecorder.finish(recorder.folder)
            finished.info.bookmarks = marks
            let title = recordingTitle(startedAt: finished.info.startedAt)
            // The app can be quit before it is transcribed.
            MeetingRecorder.setTitle(title, in: recorder.folder)
            let id = enqueue(finished, title: title)
            onEnded(id)
            return id
        } catch {
            // Too short to be a meeting, or silent throughout.
            MeetingRecorder.discard(recorder.folder)
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Ends the recording and throws it away.
    func discard() {
        guard phase == .recording, let recorder else { return }
        self.recorder = nil
        recorder.stop()
        MeetingRecorder.discard(recorder.folder)
        reset()
    }

    /// Finishes recordings that an earlier run of the app left behind, by
    /// quitting or crashing while recording or before the transcript was saved.
    /// Also those made outside Meetings.
    /// - Parameter isInUse: Whether a folder belongs to a recording that is
    ///   still being made elsewhere.
    func recoverInterruptedRecordings(except isInUse: (URL) -> Bool) async {
        for folder in MeetingRecorder.pendingFolders()
        where folder != recorder?.folder && !isInUse(folder) && !importer.hasRecording(in: folder) {
            if let finished = try? await MeetingRecorder.finish(folder) {
                if finished.info.isMeeting == false {
                    importer.enqueueRecording(finished)
                } else {
                    let date = finished.info.startedAt.formatted(date: .abbreviated, time: .shortened)
                    enqueue(finished, title: finished.info.title ?? String(localized: "Meeting, \(date)"))
                }
            } else {
                // Nothing in it that can be played.
                MeetingRecorder.discard(folder)
            }
        }
    }

    /// Ends the recording as the app quits. The next launch finishes it.
    func endForQuitting() {
        guard let recorder else { return }
        addNote()
        self.recorder = nil
        recorder.stop()
        MeetingRecorder.setTitle(recordingTitle(startedAt: startedAt), in: recorder.folder)
    }

    /// What the meeting being recorded is called: by the user or the calendar,
    /// or else by its app, like "Zoom, Dec 19, 2026 at 10:57 AM".
    private func recordingTitle(startedAt: Date) -> String {
        let named = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !named.isEmpty { return named }
        let date = startedAt.formatted(date: .abbreviated, time: .shortened)
        if let recordedCall, !recordedCall.isBrowser { return "\(recordedCall.appName), \(date)" }
        return String(localized: "Meeting, \(date)")
    }

    @discardableResult
    private func enqueue(_ finished: MeetingRecorder.Finished, title: String) -> FileImportController.Job.ID {
        importer.enqueueMeeting(
            audio: finished.audio, title: title, speaking: finished.mix.speaking,
            bookmarks: finished.info.bookmarks ?? [], discardAudio: finished.info.discardAudio == true
        )
    }

    private func fail(_ message: String) {
        errorMessage = message
        failedToStart = true
        reset()
    }

    private func reset() {
        meterTask?.cancel()
        meterTask = nil
        liveTask?.cancel()
        liveTask = nil
        live.reset()
        liveLines = []
        liveDraft = nil
        isLiveTranscriptOn = false
        bookmarks = []
        noteDraft = ""
        endsForSilence = false
        recordedCall = nil
        startedAutomatically = false
        hidePrompt()
        history = []
        phase = .idle
        isPaused = false
        recordsSystemAudio = false
    }

    // MARK: Live transcript

    /// Transcribes the meeting piece by piece for as long as it is recorded.
    /// What it writes is only for reading along: the transcript that is kept
    /// is made from the whole recording when the meeting ends.
    private func transcribeLive() async {
        let replacer = modelContainer.mainContext.vocabularyReplacer()
        var pace = MeetingLivePace()
        while !Task.isCancelled, phase == .recording {
            guard let chunk = live.next(previewInterval: pace.previewInterval, flush: isPaused) else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            let startedAt = ContinuousClock.now
            let transcript = try? await speechModels.transcribe(
                .samples(chunk.samples, sampleRate: MeetingAudio.sampleRate),
                options: TranscriptionOptions(
                    language: UserDefaults.standard.spokenLanguage, detectsUnsupportedLanguage: true
                )
            )
            guard !Task.isCancelled, phase == .recording else { return }
            pace.note(ContinuousClock.now - startedAt)
            guard let transcript else {
                // Recording continues, but nobody will consume more live audio.
                live.reset()
                liveDraft = nil
                isLiveTranscriptOn = false
                return
            }
            let text = replacer.apply(to: transcript.text).trimmingCharacters(in: .whitespacesAndNewlines)
            let line = LiveLine(id: liveLines.count, start: chunk.start, isUser: chunk.isUser, text: text)
            if chunk.isPreview {
                if !text.isEmpty { liveDraft = line }
                continue
            }
            liveDraft = nil
            guard !text.isEmpty else { continue }
            // Also the note being written, which gets its place once it is added.
            LiveLine.append(line, to: &liveLines, notedAt: bookmarks.map(\.time) + (noteDraft.isEmpty ? [] : [noteTime]))
        }
    }

    // MARK: Calls

    /// Looks whether a call has started or ended, and offers to record it or
    /// to stop recording, as the "When a Call Starts" setting says.
    private func lookForCall() async {
        let mode = MeetingDetectionMode.current
        var ignored = Set(
            (UserDefaults.standard.string(forKey: SettingsKey.meetingIgnoredApps) ?? "").split(separator: "\n").map(String.init)
        )
        // Leaving an app alone from now on does not mean that its call is over.
        if let recordedCall { ignored.remove(recordedCall.appName) }
        let found = mode == .off ? nil : await Self.findCall(ignoring: ignored)
        seenCall = seenCall.call == found ? (found, seenCall.count + 1) : (found, 1)
        // A call is one once it has been there for two looks. It is over once
        // it has been gone for five: an app can let go of the microphone for
        // a moment, as when its device changes.
        if let found, seenCall.count >= 2, activeCall != found {
            activeCall = found
            callStarted(found, mode: mode)
        } else if found == nil, seenCall.count >= 5, let ended = activeCall {
            activeCall = nil
            callEnded(ended)
        }
    }

    @concurrent
    private static func findCall(ignoring ignored: Set<String>) async -> MeetingCallDetector.Call? {
        MeetingCallDetector.currentCall(ignoring: ignored)
    }

    private func callStarted(_ call: MeetingCallDetector.Call, mode: MeetingDetectionMode) {
        guard phase == .idle else {
            if phase == .recording, recordedCall == nil { recordedCall = call }
            return
        }
        guard declinedCall != call else { return }
        if mode == .automatic {
            Task {
                guard phase == .idle else { return }
                // Known from the start. Taken back if it fails.
                startedAutomatically = true
                await startFromPanel()
                if isRecording { announceAutomaticRecording(of: call) }
            }
            return
        }
        let event = calendar.event(for: call)
        if let event { announcedEvents.insert(event.id) }
        showPrompt(
            MeetingPromptPanel.Prompt(
                title: event?.title ?? String(localized: "Meeting detected"),
                detail: call.appName,
                primaryTitle: String(localized: "Record"),
                secondaryTitle: String(localized: "Dismiss"),
                onPrimary: { [weak self] in
                    self?.hidePrompt()
                    Task { await self?.startFromPanel(for: event) }
                },
                onSecondary: { [weak self] in
                    self?.declinedCall = call
                    self?.hidePrompt()
                }
            ),
            for: .seconds(30)
        )
    }

    /// Starts a recording while the user is in another app, and says so there
    /// if it fails: the message on the Meetings page is out of sight.
    func startFromPanel(for event: MeetingEvent? = nil) async {
        await start(for: event)
        guard !isRecording, let errorMessage else { return }
        showPrompt(
            MeetingPromptPanel.Prompt(
                title: String(localized: "The meeting is not being recorded"),
                detail: errorMessage,
                primaryTitle: String(localized: "Try Again"),
                secondaryTitle: String(localized: "Dismiss"),
                onPrimary: { [weak self] in
                    self?.hidePrompt()
                    Task { await self?.startFromPanel(for: event) }
                },
                onSecondary: { [weak self] in self?.hidePrompt() }
            ),
            for: .seconds(30)
        )
    }

    /// Says that a recording made during a call has only the user's side of it.
    /// - Parameter stop: Ends that recording, which is kept.
    func offerInsteadOfMicrophone(stop: @escaping () async -> Void) {
        guard phase == .idle, let call = activeCall else { return }
        let event = calendar.event(for: call)
        showPrompt(
            MeetingPromptPanel.Prompt(
                title: String(localized: "Only your microphone is recorded"),
                detail: String(localized: "The others in the \(call.appName) call are missing."),
                primaryTitle: String(localized: "Record Meeting"),
                secondaryTitle: String(localized: "Microphone Only"),
                onPrimary: { [weak self] in
                    self?.hidePrompt()
                    Task {
                        await stop()
                        await self?.startFromPanel(for: event)
                    }
                },
                onSecondary: { [weak self] in self?.hidePrompt() }
            ),
            for: .seconds(30)
        )
    }

    /// A recording nobody asked for has to be seen, and easy to refuse.
    private func announceAutomaticRecording(of call: MeetingCallDetector.Call) {
        showPrompt(
            MeetingPromptPanel.Prompt(
                title: String(localized: "Recording this meeting"),
                detail: String(localized: "\(call.appName) · Started automatically"),
                primaryTitle: String(localized: "Keep Recording"),
                secondaryTitle: String(localized: "Don’t Record"),
                isPrimaryRecording: false,
                onPrimary: { [weak self] in self?.hidePrompt() },
                onSecondary: { [weak self] in
                    self?.declinedCall = call
                    self?.discard()
                }
            ),
            for: .seconds(30)
        )
    }

    private func callEnded(_ call: MeetingCallDetector.Call) {
        declinedCall = nil
        hidePrompt()
        guard phase == .recording, recordedCall == call else { return }
        recordedCall = nil
        // A recording that started by itself ends by itself, unless told to
        // go on. One the user started is theirs to end.
        let endsByItself = startedAutomatically
        showPrompt(
            MeetingPromptPanel.Prompt(
                title: String(localized: "\(call.appName) call ended"),
                detail: endsByItself
                    ? String(localized: "The recording ends in 15 seconds.")
                    : String(localized: "Still recording."),
                primaryTitle: String(localized: "End Meeting"),
                secondaryTitle: String(localized: "Keep Recording"),
                isPrimaryRecording: false,
                onPrimary: { [weak self] in
                    self?.hidePrompt()
                    Task { await self?.stop() }
                },
                onSecondary: { [weak self] in
                    self?.startedAutomatically = false
                    self?.hidePrompt()
                }
            ),
            for: endsByItself ? .seconds(15) : .seconds(60)
        ) { [weak self] in
            guard endsByItself, self?.startedAutomatically == true else { return }
            Task { await self?.stop() }
        }
    }

    // MARK: Calendar

    /// Offers to join and record a meeting in the calendar when it is about
    /// to start. Not during another call or recording; if that ends in the
    /// first minutes of the meeting, it is offered then.
    private func announceNextEvent() {
        guard phase == .idle, activeCall == nil,
              UserDefaults.standard.object(forKey: SettingsKey.meetingReminders) as? Bool ?? SettingsDefault.meetingReminders
        else { return }
        let now = Date.now
        guard let event = calendar.events.first(where: {
            $0.link != nil && !announcedEvents.contains($0.id)
                && $0.start.addingTimeInterval(-60) <= now && now < min($0.start.addingTimeInterval(120), $0.end)
        }), let link = event.link else { return }
        announcedEvents.insert(event.id)
        showPrompt(
            MeetingPromptPanel.Prompt(
                title: event.title,
                detail: "\(event.start.formatted(date: .omitted, time: .shortened)) · \(link.service.name)",
                primaryTitle: String(localized: "Join & Record"),
                secondaryTitle: String(localized: "Dismiss"),
                onPrimary: { [weak self] in
                    self?.hidePrompt()
                    Task { await self?.joinAndRecord(event) }
                },
                onSecondary: { [weak self] in self?.hidePrompt() }
            ),
            for: .seconds(90)
        )
    }

    /// Shows a prompt, and takes it away again after a while.
    /// - Parameter onTimeout: Called if nothing was chosen by then.
    private func showPrompt(
        _ content: MeetingPromptPanel.Prompt, for duration: Duration, onTimeout: @escaping () -> Void = {}
    ) {
        promptTask?.cancel()
        prompt.show(content)
        promptTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hidePrompt()
            onTimeout()
        }
    }

    /// Says over the other apps that something was transcribed, once no
    /// prompt is in its place. Not if the user is back by then.
    func announce(_ finished: [FinishedTranscript], onOpen: @escaping () -> Void) {
        guard let notice = FinishedTranscript.notice(for: finished) else { return }
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            while self?.promptTask != nil {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            guard !NSApp.isActive else { return }
            self?.showPrompt(
                MeetingPromptPanel.Prompt(
                    title: notice.title,
                    detail: notice.detail,
                    primaryTitle: String(localized: "Open"),
                    secondaryTitle: String(localized: "Dismiss"),
                    isPrimaryRecording: false,
                    onPrimary: { [weak self] in
                        self?.hidePrompt()
                        onOpen()
                    },
                    onSecondary: { [weak self] in self?.hidePrompt() }
                ),
                for: .seconds(20)
            )
        }
    }

    private func hidePrompt() {
        promptTask?.cancel()
        promptTask = nil
        prompt.hide()
    }

    private func updateMeters() {
        guard phase == .recording else { return }
        // Taken while paused too, so nothing old shows up on resuming.
        let (microphone, system) = peaks.take()
        guard !isPaused else { return }
        let moment = Moment(microphone: Self.meterValue(of: microphone), system: Self.meterValue(of: system))
        history.append(moment)
        watchForSilence(max(moment.microphone, moment.system))
        if history.count > Self.historyLength {
            history.removeFirst(history.count - Self.historyLength)
        }
    }

    /// Ends a recording that was forgotten, unless somebody says otherwise or
    /// anything at all.
    private func watchForSilence(_ level: Float) {
        let time = elapsed()
        if silence.note(level, at: time) {
            if endsForSilence {
                endsForSilence = false
                hidePrompt()
            }
        } else if !endsForSilence, silence.isOver(at: time) {
            endsForSilence = true
            showPrompt(
                MeetingPromptPanel.Prompt(
                    title: String(localized: "Nobody has spoken for 10 minutes"),
                    detail: String(localized: "The recording ends in a minute."),
                    primaryTitle: String(localized: "End Meeting"),
                    secondaryTitle: String(localized: "Keep Recording"),
                    isPrimaryRecording: false,
                    onPrimary: { [weak self] in
                        self?.hidePrompt()
                        Task { await self?.stop() }
                    },
                    onSecondary: { [weak self] in
                        guard let self else { return }
                        endsForSilence = false
                        silence.restart(at: elapsed())
                        hidePrompt()
                    }
                ),
                for: .seconds(60)
            ) { [weak self] in
                guard self?.endsForSilence == true else { return }
                // Paused meanwhile: the user is there after all.
                guard self?.isPaused == false else {
                    self?.endsForSilence = false
                    return
                }
                Task { await self?.stop() }
            }
        }
    }

    /// An RMS level as a meter's 0 to 1, over 50 decibels.
    nonisolated static func meterValue(of level: Float) -> Float {
        min(max((20 * log10(max(level, 1e-6)) + 50) / 50, 0), 1)
    }
}

#if DEBUG
extension MeetingController {
    /// Puts it in a state to look at, without recording anything.
    func preview(lines: [LiveLine], bookmarks: [TranscriptBookmark], error: String? = nil) {
        phase = error == nil ? .recording : .idle
        recordsSystemAudio = true
        isLiveTranscriptOn = true
        startedAt = .now.addingTimeInterval(-95)
        liveLines = lines
        self.bookmarks = bookmarks
        errorMessage = error
        failedToStart = error != nil
    }
}
#endif

/// The loudest each side has been since it was last asked. Written from the
/// audio threads, read from the main one.
nonisolated final class Peaks: @unchecked Sendable {
    private let lock = NSLock()
    private var microphone: Float = 0
    private var system: Float = 0

    func note(_ level: Float, isMicrophone: Bool) {
        lock.withLock {
            if isMicrophone {
                microphone = max(microphone, level)
            } else {
                system = max(system, level)
            }
        }
    }

    func take() -> (microphone: Float, system: Float) {
        lock.withLock {
            defer {
                microphone = 0
                system = 0
            }
            return (microphone, system)
        }
    }
}

/// The audio of the meeting under way that has not been transcribed yet.
/// Filled from the audio threads, emptied from the main one.
private nonisolated final class LiveAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var segmenter: MeetingLiveSegmenter?

    func start(hasSystemAudio: Bool) {
        lock.withLock { segmenter = MeetingLiveSegmenter(hasSystemAudio: hasSystemAudio) }
    }

    func reset() {
        lock.withLock { segmenter = nil }
    }

    func append(_ samples: UnsafeBufferPointer<Float>, isMicrophone: Bool) {
        lock.withLock { segmenter?.append(samples, isMicrophone: isMicrophone) }
    }

    func next(previewInterval: TimeInterval, flush: Bool) -> MeetingLiveSegmenter.Chunk? {
        lock.withLock { segmenter?.next(previewInterval: previewInterval, flush: flush) }
    }
}
