import AppKit
import AVFAudio
import Foundation
import AVFoundation
import PDFKit
import SwiftData
@testable import FlashWhisper

/// Uses a throwaway database, never the running app's store, microphone or models.
@main @MainActor
struct FlashWhisperChecks {
    static var count = 0
    static func check(_ condition: Bool, _ description: String) {
        guard condition else {
            print("Failed check \(count + 1) — \(description)")
            exit(1)
        }
        count += 1
    }

    static func main() async throws {
        let temp = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let support = ImportedAudioStore.directory.resolvingSymlinksInPath().path
        check(support.hasPrefix(temp.resolvingSymlinksInPath().path + "/"), "private Application Support directory")
        try migration(at: temp.appendingPathComponent("fixture.store"))
        try corrections()
        try await benchmarkChecks(in: temp)
        speakers()
        try await failedDownload()
        try profiles()
        try await firstRun()
        listTitles()
        try await failedDictations()
        try await dictationMessages()
        try navigation()
        heldShortcut()
        quitting()
        try recordingKinds()
        recordShortcut()
        try await cancelledRecordings(in: temp)
        try dictionary()
        speakerCorrections()
        try await notesAndExports(in: temp)
        try await watcher(in: temp)
        try await pipeline(in: temp.appendingPathComponent("watch", isDirectory: true))
        print("Passed \(count) FlashWhisper checks.")
    }

    static func migration(at url: URL) throws {
        let id = UUID()
        let watchID = UUID()
        do {
            let schema = Schema(versionedSchema: SchemaV4.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: config)
            let file = SchemaV4.ImportedFile(importID: id, title: "Call", transcript: "기존 기록",
                segments: [.init(text: "기존 기록", start: 1, end: 2, speaker: 0)])
            file.speakerNames = [0: "민지"]
            old.mainContext.insert(file)
            old.mainContext.insert(SchemaV4.VocabularyWord(term: "메모", replacement: "Memo"))
            old.mainContext.insert(SchemaV4.Dictation(text: "Hello"))
            try old.mainContext.save()
        }
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        do {
            let store = try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self, configurations: config)
            let ctx = store.mainContext
            let file = try ctx.fetch(FetchDescriptor<ImportedFile>())[0]
            check(file.stableID == id && file.transcript == "기존 기록", "keep file identity and text")
            check(file.speakerNames[0] == "민지" && file.segments.first?.start == 1, "keep time and speaker")
            check(!file.discardAudioAfterProcessing && file.bookmarks.isEmpty, "non-destructive migration")
            check(try ctx.fetch(FetchDescriptor<Dictation>())[0].text == "Hello", "dictation migration")
            check(try !ctx.fetch(FetchDescriptor<VocabularyWord>())[0].matchesInsideWords, "safe defaults")
            check(file.pendingWatchID == nil, "no automatic export of existing recordings")
            file.pendingWatchID = watchID
            file.pausedAt = 1
            file.mark(at: 1.5, as: .decision)
            try ctx.save()
        }
        let reopened = try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self, configurations: config)
        let resumed = try reopened.mainContext.fetch(FetchDescriptor<ImportedFile>())[0]
        check(resumed.pendingWatchID == watchID && resumed.pausedAt == 1, "pending export survives a pause")
        let marks = resumed.bookmarks
        check(marks.first?.kind == .decision && marks.first?.time == 1.5, "durable bookmarks")
    }

    /// An engine whose downloads always fail.
    private struct FailingEngine: TranscriptionEngine {
        let id = "failing"
        let displayName = "Failing"
        let models = [SpeechModel(id: "failing/model", engineID: "failing", name: "Model", summary: "",
                                  downloadSize: 1, languages: [])]
        func isInstalled(_ model: SpeechModel) async -> Bool { false }
        func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        func delete(_ model: SpeechModel) async throws {}
        func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
            throw CocoaError(.featureUnsupported)
        }
    }

    static func listTitles() {
        let date = Date(timeIntervalSince1970: 1_798_000_000).formatted(date: .abbreviated, time: .shortened)
        func title(_ title: String, meeting: Bool = true) -> String {
            ImportedFile(title: title, audioFileName: (meeting ? ImportedAudioStore.meetingPrefix : "") + "a.wav").listTitle
        }
        check(title("Microsoft Teams, \(date)") == "Microsoft Teams", "a list leaves out the date a title gets by itself")
        check(title("Microsoft Teams, \(date) budget") == "Microsoft Teams, \(date) budget", "a longer title stays")
        check(title("Budget, \(date)") == "Budget, \(date)", "the user's own title stays")
        check(title("Microsoft Teams, budget") == "Microsoft Teams, budget", "a title with an app and no date stays")
        check(title("Zoom, \(date)", meeting: false) == "Zoom, \(date)", "the name of a file stays")
        let silent = ImportedFile(title: "Meeting")
        check(!RecordingEntry.file(silent).hasSpeech, "a meeting without words counts as silent")
        silent.pausedAt = 3
        check(RecordingEntry.file(silent).hasSpeech, "a paused one does not")
    }

    static func failedDictations() async throws {
        let container = try ModelContainer.inMemory()
        let context = container.mainContext
        let suite = "FlashWhisperChecks.failedDictations"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let models = SpeechModelManager(engines: [FailingEngine()], defaults: defaults)
        let speakers = SpeakerAnalysisController()
        let controller = DictationController(
            speechModels: models, speakers: speakers, modelContainer: container, onToggleRecording: {}
        )
        let samples = (0..<16000).map { Float(sin(Double($0) / 20)) * 0.2 }
        let recording = MicrophoneRecorder.Recording(samples: samples, sampleRate: 16000)
        for storage in [DictationStorage.off, .textOnly] {
            let kept = await controller.keepFailed(recording, targetApp: nil, storage: storage)
            check(kept == nil, "a failed dictation is not kept against the setting")
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: DictationAudioStore.directory.path)) ?? []
        let none = try context.fetch(FetchDescriptor<Dictation>()).isEmpty
        check(files.isEmpty && none, "nor is its audio written")
        guard let kept = await controller.keepFailed(recording, targetApp: nil, storage: .audioAndText) else {
            check(false, "a failed dictation is kept with its audio")
            return
        }
        check(kept.transcriptionFailed && kept.existingAudioURL != nil && kept.duration == 1, "kept with its audio")
        check(RecordingEntry.dictation(kept).hasSpeech, "listed without being asked for")
        check(kept.transcriptionModelNames == nil, "no model is named for it")
        let silent = Dictation(text: "", transcriptionModelName: "Model", audioFileName: "")
        context.insert(silent)
        check(!silent.transcriptionFailed && !RecordingEntry.dictation(silent).hasSpeech, "silence is not a failure")
        let cleaner = RecordingCleaner(
            modelContainer: container,
            importer: FileImportController(speechModels: models, speakers: speakers, modelContainer: container),
            speakers: speakers
        )
        let later = Date.now.addingTimeInterval(30 * 86400)
        cleaner.deleteDictationsWithoutText(now: later)
        check(try context.fetch(FetchDescriptor<Dictation>()).map(\.persistentModelID) == [kept.persistentModelID],
              "clean-up spares what can still be transcribed")
        kept.transcript = "Hello"
        kept.transcriptionModelNames = ["Model"]
        check(!kept.transcriptionFailed, "transcribing it again settles it")
        kept.transcript = ""
        kept.transcriptionModelName = Dictation.noModel
        DictationAudioStore.delete(fileNamed: kept.audioFileName)
        kept.audioFileName = ""
        cleaner.deleteDictationsWithoutText(now: later)
        check(try context.fetch(FetchDescriptor<Dictation>()).isEmpty, "without audio there is nothing to spare")
    }

    /// Fails until told otherwise.
    private actor FlakyEngine: TranscriptionEngine, Transcriber {
        nonisolated let id = "flaky"
        nonisolated let displayName = "Flaky"
        nonisolated let models = [SpeechModel(id: "flaky/model", engineID: "flaky", name: "Model", summary: "",
                                              downloadSize: 1, languages: [])]
        nonisolated var model: SpeechModel { models[0] }
        private var fails = true
        private var delay = Duration.zero
        func recover() { fails = false }
        /// Does not notice being cancelled, like some engines.
        func wait(_ delay: Duration) { self.delay = delay }
        func isInstalled(_ model: SpeechModel) async -> Bool { true }
        func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {}
        func delete(_ model: SpeechModel) async throws {}
        func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber { self }
        func transcribe(_ audio: AudioSource, options: TranscriptionOptions,
                        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void) async throws -> Transcript {
            let end = ContinuousClock.now + delay
            while ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)); await Task.yield() }
            if fails { throw CocoaError(.featureUnsupported) }
            return Transcript(text: "Hello there.", segments: [.init(text: "Hello there.", start: 0, end: 1)])
        }
        func unload() async {}
    }

    static func dictationMessages() async throws {
        let container = try ModelContainer.inMemory()
        let suite = "FlashWhisperChecks.dictationMessages"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = FlakyEngine()
        let models = SpeechModelManager(engines: [engine], defaults: defaults)
        await models.refresh()
        models.selectedModelID = "flaky/model"
        // Stands for the app in front. No target means the user has left it.
        let front = NSRunningApplication.current
        var inserted: [String] = []
        var copied: [String] = []
        var takesText: Bool?
        let controller = DictationController(
            speechModels: models, speakers: SpeakerAnalysisController(), modelContainer: container,
            onToggleRecording: {},
            output: DictationOutput(
                frontApp: { front }, takesText: { takesText }, insert: { inserted.append($0); return true }, copy: { copied.append($0) }
            ),
            overlay: nil
        )
        func dictate(_ storage: DictationStorage, into app: NSRunningApplication?) {
            let samples = (0..<16000).map { Float(sin(Double($0) / 20)) * 0.2 }
            controller.transcribe(DictationAttempt(
                recording: .init(samples: samples, sampleRate: 16000), heldTime: .seconds(1), microphone: "Test",
                storage: storage, targetApp: app
            ))
        }
        func finish() async throws {
            for _ in 0..<250 where controller.phase != .idle { try await Task.sleep(for: .milliseconds(20)) }
            check(controller.phase == .idle, "a dictation ends")
        }
        func saved() throws -> [Dictation] { try container.mainContext.fetch(FetchDescriptor<Dictation>()) }

        dictate(.off, into: front)
        try await finish()
        check(controller.failure?.remedy == .retry(isKept: false), "a failure can be tried again without a history")
        check(try saved().isEmpty && controller.lastError != nil, "and leaves nothing behind")
        check(controller.failure!.visibleTime > DictationFailure.noModel.visibleTime, "the only copy stays longer")
        controller.dismissMessage()
        check(controller.failure == nil && controller.lastError != nil, "the main window still says so")
        controller.retry()
        check(controller.phase == .idle, "nothing to try again once dismissed")

        dictate(.audioAndText, into: front)
        try await finish()
        check(controller.failure?.remedy == .retry(isKept: true), "a failure kept in the history")
        check(try saved().map(\.transcriptionFailed) == [true], "is listed as failed")
        controller.retry()
        try await finish()
        check(try saved().count == 1 && controller.failure != nil, "failing again does not list it twice")
        await engine.recover()
        controller.retry()
        try await finish()
        check(inserted == ["Hello there."] && controller.failure == nil, "trying again inserts the text")
        check(controller.lastError == nil && controller.failedDictation == nil, "and settles the error")
        check(try saved().map(\.text) == ["Hello there."], "in place of the failed entry")

        dictate(.off, into: nil)
        try await finish()
        check(inserted.count == 1 && copied == ["Hello there."], "without a history, text for another app is copied")
        check(try saved().count == 1 && controller.waitingText == .onClipboard, "but not saved")
        dictate(.textOnly, into: nil)
        try await finish()
        check(copied.count == 1 && controller.waitingText == .inHistory, "with one, the clipboard is left alone")
        controller.dismissMessage()
        check(controller.waitingText == nil, "its message can go")

        // The first one's news must survive the second one finishing.
        dictate(.off, into: nil)
        dictate(.off, into: front)
        try await finish()
        check(controller.waitingText == .onClipboard && inserted.count == 2, "a later dictation does not hide it")
        controller.dismissMessage()

        func cancel(seconds: Int) {
            controller.keepCancelled(DictationAttempt(
                recording: .init(samples: Array(repeating: 0.1, count: 16000 * seconds), sampleRate: 16000),
                heldTime: .seconds(seconds), microphone: "Test", storage: .audioAndText, targetApp: nil
            ))
        }
        let before = try saved().count
        cancel(seconds: 0)
        check(controller.cancelled == nil, "a slip of the finger is not worth a message")
        cancel(seconds: 40)
        let long = controller.cancelled?.visibleTime
        cancel(seconds: 5)
        check(controller.cancelled != nil && long! > controller.cancelled!.visibleTime, "longer ones can be undone for longer")
        check(try saved().count == before, "what is cancelled is not in the history")
        controller.undoCancel()
        check(controller.cancelled == nil && controller.phase == .transcribing, "undo carries on")
        try await finish()
        check(inserted.count == 3, "and inserts the text")
        check(try saved().count == before + 1, "and lists it")
        cancel(seconds: 5)
        controller.dismissMessage()
        controller.undoCancel()
        check(controller.cancelled == nil && controller.phase == .idle, "nothing to undo once dismissed")
        cancel(seconds: 5)
        controller.dismissError()
        cancel(seconds: 0)
        check(controller.cancelled == nil && controller.lastCancelled != nil, "a slip does not replace the one before")
        controller.undoCancel()
        check(controller.lastCancelled == nil && controller.phase == .transcribing, "undone after its message is gone")
        try await finish()
        check(inserted.count == 4, "and inserted")

        // Cancelled while it is transcribed: the last one first.
        await engine.wait(.milliseconds(300))
        let entries = try saved().count, typed = inserted.count
        dictate(.audioAndText, into: front)
        dictate(.audioAndText, into: front)
        try await Task.sleep(for: .milliseconds(50))
        controller.cancel()
        check(controller.phase == .transcribing && controller.cancelled != nil, "the one before it goes on")
        try await finish()
        try await Task.sleep(for: .milliseconds(400))
        check(inserted.count == typed + 1 && controller.failure == nil, "and only that one is inserted")
        check(try saved().count == entries + 1, "or listed")
        dictate(.audioAndText, into: front)
        controller.cancel()
        check(controller.phase == .idle && controller.cancelled != nil, "cancelled at once")
        controller.undoCancel()
        try await finish()
        check(inserted.count == typed + 2, "undo transcribes it again")
        await engine.wait(.zero)

        takesText = false
        dictate(.off, into: front)
        try await finish()
        check(controller.waitingText == .noTextField("Hello there.", isKept: false), "says that nothing took the text")
        let copies = copied.count
        controller.copyWaitingText()
        check(copied.count == copies + 1 && controller.waitingText == nil, "and copies it")
        takesText = nil
        dictate(.textOnly, into: front)
        try await finish()
        check(controller.waitingText == nil, "not when it is uncertain")
    }

    /// The real monitor, given events by hand: no event tap is made.
    static func heldShortcut() {
        let suite = "FlashWhisperChecks.heldShortcut"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = ShortcutMonitor(store: ShortcutStore(defaults: defaults))
        var time: TimeInterval = 100
        var recording = false
        var finished = 0, cancelled = 0
        monitor.now = { time }
        monitor.isRecording = { recording }
        monitor.onStart = { _ in recording = true }
        monitor.onFinish = { _ in recording = false; finished += 1 }
        monitor.onCancel = { recording = false; cancelled += 1 }
        func send(_ type: CGEventType, _ key: Int, _ flags: CGEventFlags = []) -> Bool {
            monitor.handle(.init(type: type, keyCode: key, flags: flags.rawValue, button: 0, isRepeat: false))
        }
        let fn = Shortcut.fnKeyCode, arrow = 123, escape = 53
        _ = send(.flagsChanged, fn, .maskSecondaryFn)
        check(recording, "holding fn dictates")
        time += 0.3
        check(!send(.keyDown, arrow, .maskSecondaryFn) && cancelled == 1 && !recording, "fn-arrow is not a dictation")
        _ = send(.flagsChanged, fn)
        check(finished == 0, "and letting go of fn inserts nothing")

        _ = send(.flagsChanged, fn, .maskSecondaryFn)
        time += 20
        check(!send(.keyDown, arrow, .maskSecondaryFn) && cancelled == 1 && recording, "a key brushed while talking changes nothing")
        _ = send(.flagsChanged, 56, [.maskSecondaryFn, .maskShift])
        check(cancelled == 1 && recording, "nor does another modifier")
        _ = send(.flagsChanged, fn)
        check(finished == 1 && !recording, "letting go still inserts the text")

        _ = send(.flagsChanged, fn, .maskSecondaryFn)
        time += 20
        check(send(.keyDown, escape, .maskSecondaryFn) || send(.keyDown, escape), "esc is taken")
        check(cancelled == 2 && !recording, "esc cancels however long it took")

        // Tapped, not held.
        var handsFree = 0, taps = true, transcribing = false
        monitor.onHandsFree = { handsFree += 1 }
        monitor.tapsToDictate = { taps }
        monitor.isTranscribing = { transcribing }
        monitor.onStart = { _ in recording = true }
        _ = send(.flagsChanged, fn)
        finished = 0; cancelled = 0
        func tap() { _ = send(.flagsChanged, fn, .maskSecondaryFn); time += 0.1; _ = send(.flagsChanged, fn); time += 1 }
        tap()
        check(recording && handsFree == 1 && finished == 0, "a tap goes on without the key")
        check(!send(.keyDown, arrow) && recording, "typing does not end it")
        _ = send(.flagsChanged, fn, .maskSecondaryFn)
        _ = send(.keyDown, arrow, .maskSecondaryFn)
        _ = send(.flagsChanged, fn)
        check(recording && finished == 0 && cancelled == 0, "nor does fn-arrow")
        tap()
        check(!recording && finished == 1, "the next tap does")
        tap()
        check(send(.keyDown, escape) && cancelled == 1 && !recording, "esc cancels it")
        tap()
        recording = false
        tap()
        check(recording && handsFree == 4, "one ended elsewhere is not in the way of the next")
        tap()
        taps = false
        tap()
        check(!recording && finished == 3, "switched off, a tap just ends")
        check(!send(.keyDown, escape), "esc is left alone when idle")
        transcribing = true
        check(send(.keyDown, escape) && cancelled == 2, "and cancels a transcription")
        taps = true
        transcribing = false
        monitor.onStart = { _ in }
        tap()
        check(handsFree == 4 && !recording, "nothing goes on if it could not start")
        check(FocusedElement.takesText(role: "AXTextArea", isEditable: true) == true
              && FocusedElement.takesText(role: "AXWebArea", isEditable: false) == false
              && FocusedElement.takesText(role: "AXCell", isEditable: false) == nil, "what takes text")
    }

    static func recordingKinds() throws {
        let fm = FileManager.default
        let container = try ModelContainer.inMemory()
        let context = container.mainContext
        try fm.createDirectory(at: ImportedAudioStore.directory, withIntermediateDirectories: true)
        func add(_ title: String, _ prefix: String) -> ImportedFile {
            let name = prefix + UUID().uuidString + ".wav"
            fm.createFile(atPath: ImportedAudioStore.directory.appending(path: name).path, contents: Data([1]))
            let file = ImportedFile(title: title, importedAt: .now.addingTimeInterval(-60 * 86400), transcript: "Hi", audioFileName: name)
            context.insert(file)
            return file
        }
        let dated = "Recording, " + Date.now.formatted(date: .abbreviated, time: .shortened)
        let recording = add(dated, ImportedAudioStore.recordingPrefix)
        let older = add(dated, ""), imported = add("Interview", ""), meeting = add("Call", ImportedAudioStore.meetingPrefix)
        let paused = add("Later", ImportedAudioStore.recordingPrefix)
        paused.pausedAt = 0
        recording.title = "Shopping list"
        check(recording.isRecording && !recording.isMeeting, "a renamed recording is still a recording")
        check(older.isRecording && !imported.isRecording && !meeting.isRecording, "other kinds as before")
        try context.save()
        let models = SpeechModelManager(engines: [])
        let speakers = SpeakerAnalysisController()
        let cleaner = RecordingCleaner(
            modelContainer: container,
            importer: FileImportController(speechModels: models, speakers: speakers, modelContainer: container),
            speakers: speakers
        )
        check(cleaner.expiredCount(for: .month) == 2, "the setting counts recordings too")
        cleaner.sweep(for: .month)
        check(recording.existingAudioURL == nil && meeting.existingAudioURL == nil, "and deletes their audio")
        check(older.existingAudioURL != nil && imported.existingAudioURL != nil && paused.existingAudioURL != nil,
              "but not of older ones, imports or what is not transcribed yet")
        check(recording.transcript == "Hi", "the text stays")
        for file in [older, imported, paused] { ImportedAudioStore.delete(fileNamed: file.audioFileName) }
    }

    static func recordShortcut() {
        func store(_ name: String, _ prepare: (UserDefaults) -> Void = { _ in }) -> (ShortcutStore, UserDefaults) {
            let defaults = UserDefaults(suiteName: "FlashWhisperChecks.\(name)")!
            defaults.removePersistentDomain(forName: "FlashWhisperChecks.\(name)")
            prepare(defaults)
            return (ShortcutStore(defaults: defaults), defaults)
        }
        let space = Shortcut.key(keyCode: 49, modifiers: .option)
        let (new, defaults) = store("new")
        check(new.shortcut(for: .toggleRecording) == nil && new.isDefault, "a new user gets no recording shortcut")
        defaults.set(true, forKey: "hasCompletedOnboarding")
        check(ShortcutStore(defaults: defaults).shortcut(for: .toggleRecording) == nil, "nor after the setup")
        let (old, kept) = store("old") { $0.set(true, forKey: "hasCompletedOnboarding") }
        check(old.shortcut(for: .toggleRecording) == space, "who has been using it keeps it")
        check(ShortcutStore(defaults: kept).shortcut(for: .toggleRecording) == space, "for good")
        check(old.shortcut(for: .pushToTalk) != nil && old.shortcut(for: .pasteLast) != nil, "with the others")
        old.set(nil, for: .toggleRecording)
        check(ShortcutStore(defaults: kept).shortcut(for: .toggleRecording) == nil, "removing it lasts")
        for name in ["new", "old"] { UserDefaults.standard.removePersistentDomain(forName: "FlashWhisperChecks.\(name)") }
    }

    static func quitting() {
        check(!QuitGuard().needsConfirmation, "quits at once with nothing under way")
        check(QuitGuard(isRecording: true).needsConfirmation && QuitGuard(isDictating: true).needsConfirmation
              && QuitGuard(files: 1).needsConfirmation && QuitGuard(transcripts: 1).needsConfirmation, "asks otherwise")
        let all = QuitGuard(isRecording: true, isDictating: true, files: 2, transcripts: 1)
        check(all.detail.split(separator: "\n").count == 4 && all.detail.contains("2 files"), "says all that is lost")
    }

    static func cancelledRecordings(in temp: URL) async throws {
        let fm = FileManager.default
        let container = try ModelContainer.inMemory()
        let suite = "FlashWhisperChecks.cancelledRecordings"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = FlakyEngine()
        let models = SpeechModelManager(engines: [engine], defaults: defaults)
        await models.refresh()
        models.selectedModelID = "flaky/model"
        let importer = FileImportController(speechModels: models, speakers: SpeakerAnalysisController(), modelContainer: container)
        defer { importer.watcher.stop() }
        func files() throws -> [ImportedFile] { try container.mainContext.fetch(FetchDescriptor<ImportedFile>()) }
        func until(_ done: () throws -> Bool) async throws {
            for _ in 0..<250 { if try done() { return }; try await Task.sleep(for: .milliseconds(20)) }
        }
        func recording(_ name: String) throws -> URL {
            let folder = temp.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
            let audio = folder.appendingPathComponent("audio.wav")
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32000)!
            buffer.frameLength = 32000
            for i in 0..<32000 { buffer.floatChannelData![0][i] = Float(sin(Double(i) / 20)) * 0.2 }
            try AVAudioFile(forWriting: audio, settings: format.settings).write(from: buffer)
            return audio
        }

        // Cancelled at once, and dismissed after it failed.
        let first = try recording("cancel-now")
        let mark = TranscriptBookmark(time: 1)
        var id = importer.enqueueMeeting(audio: first, title: "Weekly", speaking: Data([1]), bookmarks: [mark])
        check(!importer.job(withID: id)!.isLostOnQuit, "a recording survives quitting")
        importer.cancel(id)
        check(importer.job(withID: id) == nil && importer.hasRecording(in: first.deletingLastPathComponent()),
              "not found a second time while it is moved to the list")
        try await until { try files().count == 1 && !fm.fileExists(atPath: first.path) }
        let kept = try files()[0]
        let id0 = id
        check(kept.isNotTranscribedYet && kept.isMeeting && kept.title == "Weekly" && kept.stableID == id, "cancelling keeps a meeting")
        check(kept.existingAudioURL != nil && kept.bookmarks == [mark] && abs(kept.duration - 2) < 0.01, "with its audio and bookmarks")
        check(RecordingEntry.file(kept).hasSpeech && !fm.fileExists(atPath: first.path), "listed once")

        let second = try recording("dismiss")
        id = importer.enqueueMeeting(audio: second, title: "Failed", speaking: Data())
        try await until { if case .failed = importer.job(withID: id)?.state { true } else { false } }
        importer.cancel(id)
        try await until { try files().count == 2 }
        check(try files().contains { $0.title == "Failed" && $0.isNotTranscribedYet }, "dismissing a failure keeps it too")

        await engine.recover()
        var announced: [[FinishedTranscript]] = []
        importer.onFinished = { announced.append($0) }
        importer.resume(kept)
        try await until { importer.jobs.isEmpty && !announced.isEmpty }
        check(announced.count == 1 && announced[0].map(\.id) == [id0] && announced[0][0].isMeeting && announced[0][0].outcome == .ready,
              "says once that it is ready")
        check(kept.transcript == "Hello there." && kept.pausedAt == nil && kept.bookmarks == [mark], "and it can be transcribed later")
        check(try files().count == 2, "in place")

        // An imported file is still the user's own.
        let third = try recording("import")
        importer.enqueue([third])
        check(importer.jobs[0].isLostOnQuit, "quitting forgets an imported file")
        importer.cancel(importer.jobs[0].id)
        try await Task.sleep(for: .milliseconds(300))
        check(try files().count == 2 && importer.jobs.isEmpty && fm.fileExists(atPath: third.path), "cancelling an import adds nothing")

        // The title is in the folder for the next launch.
        let recorder = try MeetingRecorder()
        MeetingRecorder.setTitle("Planning", in: recorder.folder)
        let info = try JSONDecoder().decode(MeetingRecorder.Info.self, from: Data(contentsOf: recorder.folder.appending(path: "info.json")))
        check(info.title == "Planning" && info.isMeeting == true, "a meeting keeps its name when the app quits")
        MeetingRecorder.discard(recorder.folder)
    }

    static func dictionary() throws {
        // Held: a context does not keep its container.
        let container = try ModelContainer.inMemory()
        let context = container.mainContext
        func words() throws -> [VocabularyWord] { try context.fetch(FetchDescriptor<VocabularyWord>()) }
        func entries(_ search: String = "") throws -> [VocabularyEntry] { VocabularyEntry.entries(in: try words(), matching: search) }

        var draft = VocabularyDraft()
        check(draft.terms.isEmpty, "nothing to add yet")
        draft.spelling = " OpenAI "
        check(draft.terms == ["OpenAI"], "a word alone corrects its capitalization")
        draft.heardAs = "open ai, opening eye , Open AI,"
        check(draft.terms == ["open ai", "opening eye"], "several ways it is heard, each once")
        draft.save(in: context)
        check(try words().count == 2 && entries().count == 1, "are one entry")
        check(context.vocabularyReplacer().apply(to: "Open AI and opening eye") == "OpenAI and OpenAI", "that corrects each")
        check(try entries("eye").first?.heardAs.count == 2 && entries("none").isEmpty, "found whole by any of them")

        draft = VocabularyDraft(try entries()[0])
        draft.heardAs = "open ai, open a i"
        check(draft.conflict(in: try words()) == nil, "an entry is not in its own way")
        draft.save(in: context)
        check(try Set(words().map(\.term)) == ["open ai", "open a i"], "editing adds and removes them")
        draft = VocabularyDraft()
        draft.spelling = "Other"
        draft.heardAs = "x, OPEN AI"
        check(draft.conflict(in: try words())?.replacement == "OpenAI", "one heard as belongs to one entry")
        context.insert(VocabularyWord(term: "a, b", replacement: "AB"))
        draft = VocabularyDraft(try entries("AB")[0])
        draft.spelling = "A-B"
        check(draft.terms == ["a, b"], "an older one with a comma stays whole")

        let existing = [VocabularyReplacer.Rule(term: "open ai", replacement: "OpenAI"), .init(term: "notion", replacement: "Notion")]
        let file = VocabularyImport(contents: """
        \u{FEFF}Kubernetes
        cube control,kubectl
        Open  AI -> OpenAi
        notion\tNotion

        cube control,other
        "Smith, J.","Smith, John"
        a,b,c
        x ->
        "open
        """, existing: existing)
        check(file.added.map(\.replacement) == ["Kubernetes", "kubectl", "Smith, John"], "words, pairs and quoted fields")
        check(file.added[2].term == "Smith, J." && file.added[0].term == "Kubernetes", "with what they are heard as")
        check(file.conflicts.map(\.current.replacement) == ["OpenAI"], "another spelling is not taken silently")
        check(file.duplicates == 2 && file.unreadable == 3, "the rest is counted")

        // Held: a context does not keep its container.
        let storeContainer = try ModelContainer.inMemory()
        let store = storeContainer.mainContext
        for rule in existing { store.insert(VocabularyWord(term: rule.term, replacement: rule.replacement)) }
        func stored() throws -> [VocabularyWord] { try store.fetch(FetchDescriptor<VocabularyWord>()) }
        try store.add(file, replacesConflicts: false, to: stored())
        check(try stored().count == 5 && stored().contains { $0.replacement == "OpenAI" }, "mine is kept")
        try store.add(VocabularyImport(contents: "open ai,OpenAi", existing: existing), replacesConflicts: true, to: stored())
        check(try stored().count == 5 && stored().contains { $0.replacement == "OpenAi" }, "or replaced when asked to")

        let rules = [VocabularyReplacer.Rule(term: "a -> \"b\", c", replacement: "x→y"),
                     .init(term: "노션", replacement: "Notion", matchesInsideWords: true)]
        let again = VocabularyImport(contents: VocabularyFile.csv(rules), existing: [])
        check(again.added == rules && again.unreadable == 0, "an exported dictionary comes back the same")
    }

    static func speakerCorrections() {
        func meeting() -> ImportedFile {
            let file = ImportedFile(title: "Call", transcript: "One two three", segments: [
                .init(text: "One", start: 0, end: 1, speaker: 0), .init(text: "two", start: 1, end: 2, speaker: 1),
                .init(text: "three", start: 2, end: 3, speaker: 2),
            ])
            file.speakerNames = [0: "Ann", 1: "Bo", 2: "Cy"]
            return file
        }
        func speakers(_ file: ImportedFile) -> [Int?] { file.segments.map(\.speaker) }
        let history = CorrectionHistory()
        let undo = UndoManager()
        undo.groupsByEvent = false
        func step(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }

        // Taking Bo's only passage takes Bo off the list and moves Cy up.
        let file = meeting()
        step { history.assign(file, index: 1, to: 0, undoManager: undo) }
        check(speakers(file) == [0, 0, 1] && file.speakerNames == [0: "Ann", 1: "Cy"], "move a passage")
        check(history.lastSummary?.contains("Ann") == true, "and say to whom")
        undo.undo()
        check(speakers(file) == [0, 1, 2] && file.speakerNames == [0: "Ann", 1: "Bo", 2: "Cy"], "undo brings the name back")
        undo.redo()
        check(speakers(file) == [0, 0, 1] && file.speakerNames == [0: "Ann", 1: "Cy"], "redo")
        history.undo(file, undoManager: undo)
        check(speakers(file) == [0, 1, 2] && file.speakerNames[1] == "Bo", "undo from the bar after a redo")

        step { history.mergeSpeaker(file, 2, into: 0, undoManager: undo) }
        check(speakers(file) == [0, 1, 0] && history.lastSummary?.contains("Cy") == true, "merge speakers")
        undo.undo()
        check(speakers(file) == [0, 1, 2] && file.speakerNames[2] == "Cy", "undo merging speakers")
        step { history.mergeUp(file, index: 1, undoManager: undo) }
        check(file.segments.count == 2, "merge passages")
        undo.undo()
        check(file.segments.count == 3 && speakers(file) == [0, 1, 2], "undo merging passages")

        let same = meeting()
        let quiet = CorrectionHistory()
        quiet.assign(same, index: 0, to: 0)
        quiet.assign(same, index: 9, to: 1)
        check(!quiet.canUndo(same), "nothing to undo if nothing changed")
        // Nobody is left without a passage, so the numbers stay as they are.
        same.segments[2].speaker = 1
        same.speakerNames = [0: "Ann", 1: "Bo"]
        quiet.assign(same, index: 1, to: 0)
        same.renameSpeaker(0, to: "Anna")
        quiet.undo(same)
        check(speakers(same) == [0, 1, 1] && same.speakerNames == [0: "Anna", 1: "Bo"], "a name given since stays")
        let renumbered = meeting()
        quiet.mergeSpeaker(renumbered, 1, into: 0)
        renumbered.renameSpeaker(1, to: "Cyd")
        check(!quiet.canUndo(renumbered), "nor is one overwritten after the speakers were renumbered")
        let many = meeting()
        for turn in 0..<20 { quiet.assign(many, index: 0, to: turn.isMultiple(of: 2) ? 1 : 2) }
        var undone = 0
        while quiet.canUndo(many) { quiet.undo(many); undone += 1 }
        check(undone == 20 && speakers(many) == [0, 1, 2], "undo a run of number keys")
    }

    static func navigation() throws {
        let container = try ModelContainer.inMemory()
        let context = container.mainContext
        let dictation = Dictation(text: "Hello")
        context.insert(dictation)
        try context.save()
        let navigation = AppNavigation()
        navigation.selection = .home
        navigation.home.search = "hel"
        navigation.home.filter = .dictations
        navigation.home.opened = .dictation(dictation)
        let meeting = UUID()
        navigation.show(.meetings)
        navigation.meetings.openID = meeting
        navigation.show(.home)
        check(navigation.home.opened != nil && navigation.home.search == "hel", "a page comes back as it was left")
        navigation.show(.home)
        check(navigation.home.opened == nil, "choosing the page again goes back to its list")
        check(navigation.home.search == "hel" && navigation.home.filter == .dictations, "with its search and filter")
        check(navigation.meetings.openID == meeting, "and leaves the other page alone")

        navigation.home.opened = .file(UUID())
        navigation.show(.vocabulary)
        navigation.showImports()
        check(navigation.selection == .home && navigation.home.opened == nil, "an import shows its progress")

        navigation.meetingPhaseChanged(to: .recording, startedAutomatically: true)
        check(navigation.meetings.openID == meeting, "a meeting nobody started takes nothing away")
        navigation.meetingPhaseChanged(to: .recording, startedAutomatically: false)
        check(navigation.meetings.openID == nil, "one the user started is shown")
        navigation.meetings.leftLiveMeeting = true
        navigation.meetingPhaseChanged(to: .saving, startedAutomatically: false)
        check(navigation.meetings.leftLiveMeeting, "ending it does not bring it back")
        navigation.meetingPhaseChanged(to: .idle, startedAutomatically: false)
        check(!navigation.meetings.leftLiveMeeting, "the next one is shown again")

        let ended = UUID()
        navigation.meetingEnded(ended)
        check(navigation.meetings.openID == ended, "an ended meeting is shown, wherever it was ended")
        navigation.meetingEnded(UUID())
        check(navigation.meetings.openID == ended, "not in place of another one being read")
        navigation.showLiveMeeting()
        check(navigation.meetings.openID == nil && navigation.selection == .meetings, "back to the one being recorded")
        navigation.meetings.leftLiveMeeting = true
        navigation.meetingEnded(UUID())
        check(navigation.meetings.openID == nil, "nor in place of the list")
        navigation.meetings.leftLiveMeeting = false

        let ready = FinishedTranscript(id: ended, title: "Weekly", isMeeting: true, outcome: .ready)
        let failed = FinishedTranscript(id: UUID(), title: "Talk.mp3", outcome: .failed("No model"))
        navigation.home.opened = .file(UUID())
        navigation.open([ready])
        check(navigation.selection == .meetings && navigation.meetings.openID == ended, "a finished meeting opens")
        navigation.open([failed])
        check(navigation.selection == .home && navigation.home.opened?.id == AnyHashable(failed.id), "and so does a file")
        navigation.open([ready, failed])
        check(navigation.home.opened == nil, "several are shown in the list")
        check(FinishedTranscript.notice(for: []) == nil, "nothing finished, nothing said")
        check(FinishedTranscript.notice(for: [ready])! == ("Transcript ready", "Weekly"), "one is named")
        check(FinishedTranscript.notice(for: [ready, failed])! == ("1 transcript ready", "1 could not be transcribed."), "failures are counted")

        let panelSuite = "FlashWhisperChecks.meetingPanel", panelDefaults = UserDefaults(suiteName: panelSuite)!
        defer { panelDefaults.removePersistentDomain(forName: panelSuite) }
        func wanted(_ underWay: Bool, _ active: Bool) -> Bool {
            MeetingRecordingPanel.isWanted(isUnderWay: underWay, isAppActive: active, defaults: panelDefaults)
        }
        check(wanted(true, false) && !wanted(true, true) && !wanted(false, false), "meeting controls only over other apps")
        panelDefaults.set(false, forKey: SettingsKey.meetingControls)
        check(!wanted(true, false), "and not when switched off")

        navigation.open(dictation)
        check(navigation.home.search.isEmpty && navigation.home.opened?.exists == true, "open a dictation")
        dictation.delete()
        check(navigation.home.opened?.exists == false, "not one that is deleted")
        try context.save()
        check(navigation.home.opened?.exists == false, "nor once that is saved")
    }

    static func failedDownload() async throws {
        let suite = "FlashWhisperChecks.failedDownload"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = SpeechModelManager(engines: [FailingEngine()], defaults: defaults)
        func hasFailed() -> Bool {
            if case .failed = manager.installState(of: manager.models[0]) { true } else { false }
        }
        await manager.refresh()
        manager.download(manager.models[0])
        for _ in 0..<100 where !hasFailed() { try await Task.sleep(for: .milliseconds(20)) }
        check(hasFailed(), "report a failed download")
        await manager.refresh()
        check(hasFailed(), "keep a failed download's message on refresh")
    }

    static func speakers() {
        /// A timeline in which each speaker talks for the given seconds in turn.
        func timeline(_ turns: [(speaker: Int, seconds: Int)]) -> (SpeakerTimeline, [Transcript.Segment]) {
            var probabilities: [Float] = []
            var segments: [Transcript.Segment] = []
            var time = 0
            for turn in turns {
                for _ in 0..<(turn.seconds * 100) {
                    for speaker in 0..<8 { probabilities.append(speaker == turn.speaker ? 0.9 : 0) }
                }
                segments.append(.init(text: "", start: Double(time), end: Double(time + turn.seconds)))
                time += turn.seconds
            }
            return (SpeakerTimeline(probabilities: probabilities, frameCount: time * 100, speakerCount: 8), segments)
        }
        func assigned(_ turns: [(speaker: Int, seconds: Int)]) -> [Int?] {
            let (timeline, segments) = timeline(turns)
            return timeline.assigningSpeakers(to: segments).map(\.speaker)
        }
        check(assigned([(0, 300), (2, 1), (1, 300), (3, 2), (1, 60)]) == [0, 0, 1, 1, 1], "drop phantom speakers")
        check(assigned([(2, 1), (0, 300), (1, 300)]) == [0, 0, 1], "phantom speaker at the start")
        check(assigned([(0, 5), (1, 1)]) == [0, 1], "keep a brief speaker in a short recording")
        check(assigned([(0, 11), (1, 1500)]) == [0, 1], "keep a few sentences in a long recording")
    }

    static func corrections() throws {
        let r = VocabularyReplacer(rules: [
            .init(term: "노션", replacement: "Notion"), .init(term: "플래시 위스퍼", replacement: "FlashWhisper"),
            .init(term: "cat", replacement: "CAT"), .init(term: "Notion", replacement: "wrong")
        ])
        check(r.apply(to: "이노션 캠페인") == "이노션 캠페인", "Korean prefix")
        check(r.apply(to: "노션에서 확인") == "Notion에서 확인", "Korean particle")
        check(r.apply(to: "노션북") == "노션북", "Korean compound")
        check(r.apply(to: "category cat") == "category CAT", "Latin boundaries")
        check(r.apply(to: "플래시  위스퍼를".decomposedStringWithCanonicalMapping) == "FlashWhisper를", "NFD")
        let partial = VocabularyReplacer(rules: [.init(term: "노션", replacement: "Notion", matchesInsideWords: true)])
        check(partial.apply(to: "이노션") == "이Notion", "explicit partial replacement")
        var source = Transcript(text: "플래시 위스퍼를 테스트합니다.", segments: [
            .init(text: "플래시", start: 0, end: 1), .init(text: "위스퍼를 테스트합니다.", start: 1, end: 2)
        ])
        let result = r.apply(to: source, offset: 10)
        check(result.text == "FlashWhisper를 테스트합니다.", "whole transcript")
        check(result.segments.first?.text == result.text && result.segments.count == 1, "joined phrase")
        check(result.segments.first?.start == 10 && result.segments.last?.end == 12, "preserve timings")
        check(TranscriptExport.subtitles(from: result.segments).contains(result.text), "SRT matches body")
        var split = Transcript(text: "이노션 캠페인", segments: [
            .init(text: "이", start: 0, end: 1), .init(text: "노션 캠페인", start: 1, end: 2)
        ])
        check(r.apply(to: split) == split, "timing cut inside Korean brand is not a word boundary")
        split.text = "이 노션 캠페인"
        check(r.apply(to: split).text == "이 Notion 캠페인", "real space remains a word boundary")
        split = Transcript(text: "노션에서 플래시 위스퍼를 확인", segments: [
            .init(text: "노션에서 플래시", start: 0, end: 1), .init(text: "위스퍼를", start: 1, end: 2),
            .init(text: "확인", start: 2, end: 3)
        ])
        check(r.apply(to: split).segments.map(\.text) == ["Notion에서 FlashWhisper를", "확인"], "multiple edits keep unrelated cuts")
        split.segments[1].start = 3
        split.segments[1].end = 4
        check(r.apply(to: split).text == "Notion에서 플래시 위스퍼를 확인", "do not join across a pause")
        let partialTiming = Transcript(text: "노션에서 나머지 문장", segments: [.init(text: "노션에서", start: 0, end: 1)])
        check(r.apply(to: partialTiming).text == "Notion에서 나머지 문장", "retain untimed speech")
        source.segments[0].speaker = 0
        source.segments[1].speaker = 1
        check(r.apply(to: source).text == source.text && r.apply(to: source).segments.count == 2, "speaker boundary")
        let entry = Dictation(text: "할수 있습니다.", segments: [.init(text: "할수 있습니다.", start: 0, end: 2)])
        entry.replaceSegment(at: 0, with: "할 수 있습니다.")
        check(entry.textWithSpeakers == "할 수 있습니다.", "whitespace-only edit reaches copy")
        check(RecordingEntry.dictation(entry).matches("할 수"), "whitespace-only edit reaches search")
        check(TranscriptExport.plainText(of: entry) == entry.text, "TXT matches copy")
        entry.replaceSegment(at: 0, with: "할 수\n있습니다.")
        check(entry.segments.count == 2 && entry.transcript == "할 수 있습니다.", "split")
        entry.mergeSegmentWithPrevious(at: 1)
        check(entry.segments.count == 1 && entry.segments.first?.end == 2, "merge")
        let name = Dictation(text: "FlashWhisper", segments: [.init(text: "FlashWhisper", start: 0, end: 1)])
        name.replaceSegment(at: 0, with: "Flash\nWhisper")
        check(name.transcript == "FlashWhisper", "split inside a name")
    }

    static func firstRun() async throws {
        let domain = "FlashWhisperChecks-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let models = SpeechModelManager(engines: [PreviewTranscriptionEngine()], defaults: defaults)
        await models.refresh()
        check(models.firstModels(for: "en").first?.id == "preview/small", "prefer small English model")
        let korean = models.firstModels(for: "ko")
        check(korean.map(\.id) == ["preview/large"], "exclude incompatible models")
        models.download(korean[0])
        for _ in 0..<100 {
            if models.installState(of: korean[0]) == .installed { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        check(models.selectedModel == korean[0], "select downloaded model")
        check(models.firstModels(for: "en").first == korean[0], "reuse selected model")
        let trial = try await models.transcribe(.samples(Array(repeating: 0, count: 16_000), sampleRate: 16_000),
            options: .init(language: "ko"))
        check(trial.text.contains("Large") && trial.language == "ko", "try the selected model")
        // "preview/small" is not on this Mac yet, and only knows English.
        check(LanguageMismatch(language: "ko", models: models) == nil, "a multilingual model knows Korean")
        models.download(models.models[0])
        for _ in 0..<100 where models.installState(of: models.models[0]) != .installed {
            try await Task.sleep(for: .milliseconds(50))
        }
        models.selectedModelID = "preview/small"
        let mismatch = LanguageMismatch(language: "ko", models: models)
        check(mismatch?.model.id == "preview/small", "an English model does not")
        check(mismatch?.alternatives.map(\.id) == ["preview/large"], "offer the installed model that does")
        check(LanguageMismatch(language: "en", models: models) == nil, "nothing to say about its own language")
        check(LanguageMismatch(language: "", models: models) == nil, "nor about Auto-detect")
        try await models.delete(korean[0])
        check(LanguageMismatch(language: "ko", models: models)?.alternatives.isEmpty == true, "or one to download")
        for goal in StartGoal.allCases {
            var step = OnboardingStep.welcome
            var seen = [step]
            while let next = step.next(for: goal) {
                check(next.previous(for: goal) == step, "Back goes to the step before")
                step = next
                seen.append(step)
            }
            check(seen == [.welcome] + OnboardingStep.steps(for: goal), "every step is reached")
        }
    }

    static func profiles() throws {
        check(!DictationStorage.off.keepsText && !DictationStorage.off.keepsAudio, "private dictation")
        check(DictationStorage.textOnly.keepsText && !DictationStorage.textOnly.keepsAudio, "text only")
        check(DictationStorage.audioAndText.keepsText && DictationStorage.audioAndText.keepsAudio, "default storage")
        var profile = DictationProfile(id: "com.example.demo", name: "Demo", style: .message, language: "ko")
        check(profile.options(defaultLanguage: "en").language == "ko", "app override")
        check(profile.options(defaultLanguage: nil).cleanSpeech == true, "clean mode")
        let source = Transcript(text: "Thanks.", segments: [.init(text: "Thanks.", start: 0, end: 1)])
        let chat = profile.format(source, after: nil)
        check(chat.text == "Thanks" && chat.segments[0].text == "Thanks", "message")
        check(profile.format(.init(text: "OK?"), after: nil).text == "OK?", "question")
        profile.style = .email
        check(profile.format(chat, after: nil) == source, "email")
        profile.style = .code
        check(profile.format(.init(text: "appID"), after: "").text == "appID", "identifier")
        check(DictationProfile.read(try JSONEncoder().encode([profile])) == [profile], "persistent profile")
    }

    static func notesAndExports(in folder: URL) async throws {
        let lines: [Transcript.Segment] = [
            .init(text: "다음 주 배포를 확정했습니다.", start: 0, end: 2.25, speaker: 0),
            .init(text: "I'll send the plan <today> & review.", start: 2.25, end: 6, speaker: 1),
            .init(text: "다음 주 일정입니다.", start: 6, end: 8, speaker: 1)
        ]
        let file = ImportedFile(title: "Demo", duration: 8, transcript: lines.map(\.text).joined(separator: " "), segments: lines)
        file.speakerNames = [0: "민지", 1: "Alex"]
        file.mark(at: 7, as: .bookmark)
        let notes = MeetingNotes(segments: lines, names: file.speakerNames, marks: file.bookmarks)
        check(!notes.summary.isEmpty && notes.decisions.map(\.index) == [0], "summary and decisions")
        check(notes.actions.map(\.index) == [1] && notes.actions[0].speaker == "Alex", "action grounding")
        check(notes.markdown.contains("0:02") && notes.markdown.contains("- [ ]"), "timestamp and task")
        let hits = TranscriptSearch(segments: lines, query: "다음 주", speaker: 1)
        file.bookmarks = [.init(time: 7, note: "Ask Ann"), .init(time: 1, note: "Budget"), .init(time: 3)]
        let own = MeetingNotes(segments: lines, names: [:], marks: file.bookmarks)
        check(own.own.map(\.text) == ["Budget", "Ask Ann"] && own.own.map(\.index) == [0, 2], "the user's notes")
        check(own.markdown.contains("## Your notes\n\n- Budget  (0:01)"), "are copied first")
        check(RecordingEntry.file(file).matches("ask ann") && !RecordingEntry.file(file).matches("Ask Bo"), "notes are searched")
        func row(_ term: String) -> String { String(RecordingSnippet.make(of: file, matching: term).characters) }
        check(row("ask") == "Your note: Ask Ann" && row("배포").hasPrefix("다음 주"), "a row shows the note it was found by")
        let noted = Dictation(text: "Hello")
        check(!RecordingEntry.dictation(noted).matches("Budget"), "no notes, nothing to find")
        noted.bookmarks = [.init(time: 0, note: "Budget")]
        check(RecordingEntry.dictation(noted).matches("budget"), "also those of dictations")
        check(TranscriptBookmark(time: 0, note: " x").hasNote && !TranscriptBookmark(time: 0, note: " ").hasNote, "a mark is not a note")
        file.bookmarks = [.init(time: 7)]

        var live: [MeetingController.LiveLine] = []
        func say(_ text: String, at time: Double, user: Bool = false, notes: [Double] = []) {
            MeetingController.LiveLine.append(.init(id: live.count, start: time, isUser: user, text: text), to: &live, notedAt: notes)
        }
        say("One.", at: 1)
        say("Two.", at: 5)
        check(live.map(\.text) == ["One. Two."], "one side going on is a paragraph")
        say("Three.", at: 9, notes: [7])
        check(live.map(\.text) == ["One. Two.", "Three."] && live[1].start == 9, "what follows a note is below it")
        say("Four.", at: 12, notes: [7])
        check(live.count == 2 && live[1].text == "Three. Four.", "and goes on from there")
        say("Five.", at: 14, user: true, notes: [7])
        check(live.count == 3, "the other side is apart")

        // Ten moments a second.
        var silence = MeetingSilence(), time = 0.0
        func hear(_ level: Float, for seconds: Double) {
            for _ in 0..<Int(seconds * 10) { time += 0.1; silence.note(level, at: time) }
        }
        hear(0.4, for: 5)
        hear(0.02, for: 590)
        check(!silence.isOver(at: time), "a quiet stretch is not the end")
        silence.note(0.9, at: time)
        hear(0.02, for: 11)
        check(silence.isOver(at: time), "a door does not count as talk")
        silence.restart(at: time)
        check(!silence.isOver(at: time), "keeping on starts anew")
        hear(0.02, for: 590)
        hear(0.15, for: 1)
        hear(0.02, for: 590)
        check(!silence.isOver(at: time), "quiet speech counts")

        check(hits.matches == [2] && hits.rows == [1, 2], "speaker filter keeps original indices")
        check(file.bookmarks[0].index(in: lines) == 2, "bookmark lookup")
        check(TranscriptExport.markdown(of: file).contains("0:07"), "bookmarks in Markdown")
        let vtt = TranscriptExport.subtitles(from: lines, webVTT: true)
        check(vtt.hasPrefix("WEBVTT\n\n") && vtt.contains("00:00:02.250") && vtt.contains("&lt;today&gt; &amp;"), "WebVTT")
        check(TranscriptExport.subtitles(from: lines).contains("00:00:02,250"), "SubRip")
        let words = file.transcript
        let long = ImportedFile(title: "Long", duration: 7200, transcript: Array(repeating: words, count: 400).joined(separator: "\n"))
        let pdf = PDFDocument(data: try TranscriptPages.pdf(of: long))!
        let printed = pdf.string!.filter { !$0.isWhitespace }
        check(pdf.pageCount > 5 && printed.components(separatedBy: "Alex").count == 1, "a long PDF has pages")
        check(printed.components(separatedBy: "<today>").count == 401, "and loses nothing between them")
        let short = PDFDocument(data: ExportDocument(file, format: .pdf)!.data)!.string!
        check(short.contains("Alex") && short.contains("민지") && short.contains("0:07"), "names and bookmarks in PDF")
        let word = try NSAttributedString(data: ExportDocument(file, format: .word)!.data, options: [
            .documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil).string
        check(word.contains("Demo") && word.contains("Alex  0:02") && word.contains("배포를 확정"), "Word")
        check(ExportDocument(Dictation(text: "Untimed"), format: .pdf) != nil, "a PDF needs no timing")
        let one = Release(version: "1", date: nil, changes: []), two = Release(version: "2", date: nil, changes: [])
        check(!Release.hasNews(seen: "", in: [one]) && Release.hasNews(seen: "1", in: [two, one])
              && !Release.hasNews(seen: "2", in: [two, one]), "release notes show up after an update only")
        let original = folder.appendingPathComponent("Demo.md")
        try "keep".write(to: original, atomically: true, encoding: .utf8)
        let document = ExportDocument(file, format: .markdown)!
        let first = try await document.write(in: folder)
        let second = try await document.write(in: folder)
        check(first != second && first != original, "unique output names")
        check(try String(contentsOf: original, encoding: .utf8) == "keep", "existing files preserved")
        check(ExportDocument(Dictation(text: "Untimed"), format: .webVTT) == nil, "skip untimed subtitles")
    }

    static func watcher(in folder: URL) async throws {
        let source = folder.appendingPathComponent("test.wav")
        let original = try await FolderSnapshot.scan(folder)
        try Data([1]).write(to: source)
        let first = try await FolderSnapshot.scan(folder)
        check(first.ready(since: original, excluding: original).isEmpty, "wait for stable media")
        try Data([1, 2]).write(to: source)
        let changed = try await FolderSnapshot.scan(folder)
        check(changed.ready(since: first, excluding: original).isEmpty, "file still growing")
        let ready = try await FolderSnapshot.scan(folder)
        check(ready.ready(since: changed, excluding: original) == ["test.wav"], "one ready file \(changed) / \(ready)")
        check(ready.ready(since: changed, excluding: ready).isEmpty, "no duplicate imports")
    }

    static func makeWAV(_ url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let audio = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].initialize(repeating: 0, count: 32_000)
        try audio.write(from: buffer)
    }

    static func pipeline(in folder: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let sample = folder.appendingPathComponent("existing.wav")
        try makeWAV(sample)
        let container = try ModelContainer.inMemory()
        let engine = PausableFixture()
        let models = SpeechModelManager(engines: [engine])
        await models.refresh()
        models.selectedModelID = engine.model.id
        let importer = FileImportController(speechModels: models, speakers: SpeakerAnalysisController(), modelContainer: container)
        defer { importer.watcher.stop() }
        try fm.createDirectory(at: ImportedAudioStore.directory, withIntermediateDirectories: true)
        await importer.watcher.choose(ImportedAudioStore.directory)
        check(importer.watcher.directory == nil && importer.watcher.issue != nil, "prevent recursive media imports")
        let alias = folder.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: ImportedAudioStore.directory)
        await importer.watcher.choose(alias)
        check(importer.watcher.directory == nil, "reject symlinks into managed storage")
        await importer.watcher.choose(folder)
        importer.watcher.output = .both
        for number in 1...5 {
            for separator in [" ", "_"] {
                try fm.copyItem(at: sample, to: folder.appendingPathComponent("Demo\(separator)\(number).wav"))
            }
        }
        let descriptor = FetchDescriptor<ImportedFile>()
        var paused = false
        var resumed = false
        var outputs = [String]()
        for _ in 0..<300 {
            try await Task.sleep(for: .milliseconds(100))
            if let failed = importer.jobs.first(where: { if case .failed = $0.state { true } else { false } }) {
                check(false, "import failed \(failed.state)")
            }
            if !paused, let job = importer.jobs.first(where: { $0.live?.fraction == 0.5 }) {
                importer.pause(job.id)
                paused = true
            }
            if paused, !resumed, let item = try container.mainContext.fetch(descriptor).first(where: { $0.pausedAt != nil }) {
                check(item.pendingWatchID != nil && item.transcript == "First.", "pause without exporting a partial transcript")
                importer.resume(item)
                resumed = true
            }
            outputs = try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".vtt") || $0.hasSuffix(".md") }
            if outputs.count == 20, importer.jobs.isEmpty { break }
        }
        let files = try container.mainContext.fetch(descriptor)
        check(paused && resumed, "watch folder pause and resume")
        check(files.count == 10 && files.allSatisfy { $0.title != "existing" }, "only new files imported")
        check(outputs.filter { $0.hasSuffix(".md") }.count == 10 && outputs.filter { $0.hasSuffix(".vtt") }.count == 10,
              "two collision-safe exports for each item \(outputs.count), \(importer.watcher.outputIssue ?? "")")
        let resumedFile = files.first { $0.transcript == "First. Last." }
        check(resumedFile?.segments.last?.start == 1 && resumedFile?.pendingWatchID == nil, "resume from one second")
        var complete = 0
        for name in outputs {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            if text.contains("First.") && text.contains("Last.") { complete += 1 }
        }
        check(complete == 2, "resumed recording exported once per format, with both parts")

        let stored = try await ImportedAudioStore.storeMeeting(sample, speaking: Data())
        let meeting = ImportedFile(title: "Meeting", duration: 2, transcript: "Keep this.", audioFileName: stored)
        container.mainContext.insert(meeting)
        meeting.mark(at: 1)
        try container.mainContext.save()
        meeting.discardProcessedAudio()
        check(meeting.existingAudioURL != nil, "keep audio by default")
        meeting.discardAudioAfterProcessing = true
        meeting.pausedAt = 1
        meeting.discardProcessedAudio()
        check(meeting.existingAudioURL != nil, "retain audio until completion")
        meeting.pausedAt = nil
        meeting.discardProcessedAudio()
        check(meeting.existingAudioURL == nil && meeting.transcript == "Keep this." && meeting.bookmarks.count == 1,
              "opt-in cleanup preserves transcript and bookmarks")
        check(fm.fileExists(atPath: sample.path), "source untouched")
    }
}

/// Only the inference is simulated. The real importer decodes two-second WAVs,
/// pauses on the first model update, saves with SwiftData and exports to disk.
private actor PausableFixture: TranscriptionEngine, Transcriber {
    nonisolated let id = "fixture"
    nonisolated let displayName = "Fixture"
    nonisolated let model = SpeechModel(id: "fixture/one", engineID: "fixture", name: "Test",
                                        summary: "", downloadSize: 0, languages: [])
    nonisolated var models: [SpeechModel] { [model] }
    var first = true

    func isInstalled(_ model: SpeechModel) -> Bool { true }
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) {}
    func delete(_ model: SpeechModel) {}
    func loadTranscriber(for model: SpeechModel) -> any Transcriber { self }
    func unload() {}

    func transcribe(_ audio: AudioSource, options: TranscriptionOptions,
                    onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void) async throws -> Transcript {
        if first {
            first = false
            onProgress(.init(fraction: 0.5, text: "First.", segments: [.init(text: "First.", start: 0, end: 1)]))
            try await Task.sleep(for: .seconds(15))
        }
        return Transcript(text: "Last.", segments: [.init(text: "Last.", start: 0, end: 1)])
    }
}
