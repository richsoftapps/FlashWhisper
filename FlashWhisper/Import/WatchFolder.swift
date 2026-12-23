import Observation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Existing files establish a baseline. Observe only direct children, and wait for
/// two unchanged scans so a copy in progress is not immediately decoded.
nonisolated struct FolderSnapshot: Codable, Equatable, Sendable {
    struct Stamp: Codable, Equatable, Sendable {
        let bytes: Int
        let modified: Date
    }
    var files: [String: Stamp] = [:]

    @concurrent
    static func scan(_ folder: URL) async throws -> Self {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )
        var snapshot = Self()
        for url in urls {
            try Task.checkCancellation()
            guard let type = UTType(filenameExtension: url.pathExtension),
                  type.conforms(to: .audio) || type.conforms(to: .movie),
                  let attributes = try? url.resourceValues(forKeys: keys),
                  attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let size = attributes.fileSize, let modified = attributes.contentModificationDate else { continue }
            snapshot.files[url.lastPathComponent] = Stamp(bytes: size, modified: modified)
        }
        return snapshot
    }

    func ready(since previous: Self, excluding handled: Self) -> [String] {
        files.keys.filter { name in
            guard let stamp = files[name], stamp.bytes > 0 else { return false }
            return stamp == previous.files[name] && stamp != handled.files[name]
        }.sorted()
    }
}

@Observable
final class WatchFolder {
    enum Output: String, Codable, CaseIterable {
        case none, markdown, webVTT, both

        var title: LocalizedStringKey {
            switch self {
            case .none: "Keep in Home"
            case .markdown: "Markdown"
            case .webVTT: "WebVTT"
            case .both: "Markdown and WebVTT"
            }
        }

        var formats: [TranscriptExport] {
            switch self {
            case .none: []
            case .markdown: [.markdown]
            case .webVTT: [.webVTT]
            case .both: [.markdown, .webVTT]
            }
        }
    }

    private struct Configuration: Codable {
        let id: UUID
        let directory: URL
        var handled: FolderSnapshot
        var output: Output = .none
    }

    private var configuration: Configuration?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private weak var importer: FileImportController?
    private(set) var issue: String?
    private(set) var outputIssue: String?
    private(set) var choosing = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: SettingsKey.watchFolder) {
            configuration = try? JSONDecoder().decode(Configuration.self, from: data)
        }
    }

    var directory: URL? { configuration?.directory }
    var output: Output {
        get { configuration?.output ?? .none }
        set {
            configuration?.output = newValue
            outputIssue = nil
            persist()
        }
    }

    func start(importer: FileImportController) {
        self.importer = importer
        restart()
    }

    func choose(_ folder: URL) async {
        guard canWatch(folder) else { return }
        choosing = true
        defer { choosing = false }
        do {
            let snapshot = try await FolderSnapshot.scan(folder)
            configuration = Configuration(id: UUID(), directory: folder, handled: snapshot)
            persist()
            restart()
        } catch {
            issue = error.localizedDescription
        }
    }

    func stop() {
        configuration = nil
        persist()
        restart()
    }

    private func persist() {
        defaults.set(configuration.flatMap { try? JSONEncoder().encode($0) }, forKey: SettingsKey.watchFolder)
    }

    // A stored import would itself trigger the next import. Recheck on startup
    // in case a previously chosen path now points into application storage.
    private func canWatch(_ folder: URL) -> Bool {
        let storage = ImportedAudioStore.directory.deletingLastPathComponent().resolvingSymlinksInPath().path
        let path = folder.resolvingSymlinksInPath().path
        guard path != storage, !path.hasPrefix(storage + "/") else {
            issue = String(localized: "Choose a folder outside FlashWhisper’s own storage.")
            return false
        }
        return true
    }

    private func restart() {
        poll?.cancel()
        issue = nil
        outputIssue = nil
        guard let directory, let id = configuration?.id, canWatch(directory) else { return }
        poll = Task { [weak self] in
            var previous = FolderSnapshot()
            while !Task.isCancelled {
                do {
                    let current = try await FolderSnapshot.scan(directory)
                    guard let self, self.configuration?.id == id, !Task.isCancelled else { return }
                    self.accept(current, after: previous)
                    previous = current
                } catch {
                    if !Task.isCancelled { self?.issue = error.localizedDescription }
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func accept(_ snapshot: FolderSnapshot, after previous: FolderSnapshot) {
        guard let config = configuration, let importer else { return }
        issue = nil
        let ready = snapshot.ready(since: previous, excluding: config.handled)
        let remaining = config.handled.files.filter { snapshot.files[$0.key] != nil }
        if remaining.count != config.handled.files.count {
            configuration?.handled.files = remaining
            persist()
        }
        guard !ready.isEmpty else { return }
        guard importer.canTranscribe else {
            issue = String(localized: "Choose a model to transcribe new files.")
            return
        }
        for name in ready {
            let url = config.directory.appendingPathComponent(name)
            guard !importer.jobs.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { continue }
            let stamp = snapshot.files[name]
            let watchID = config.id
            importer.enqueue([url], watchID: watchID) { [weak self] in
                guard let self, self.configuration?.id == watchID else { return }
                self.configuration?.handled.files[name] = stamp
                self.persist()
            }
        }
    }

    func export(_ file: any SavedTranscript, id: UUID) {
        guard configuration?.id == id, let directory else { return }
        let formats = output.formats
        guard !formats.isEmpty else { return }
        Task {
            let title = file.title
            // Wait for speaker names before writing Markdown.
            if let importer { await importer.waitForSpeakers(file) }
            guard file.modelContext != nil, !file.isDeleted else { return }
            for format in formats {
                guard configuration?.id == id, output.formats.contains(format) else { continue }
                guard let document = ExportDocument(file, format: format) else {
                    outputIssue = String(localized: "No matching transcript or subtitle cues in \(title).")
                    continue
                }
                do {
                    try await document.write(in: directory)
                    if let warning = TranscriptExport.omissionMessage(document.omittedSentences) {
                        outputIssue = "\(title) — \(warning)"
                    }
                } catch {
                    outputIssue = "\(title) — \(error.localizedDescription)"
                }
            }
        }
    }
}

struct WatchFolderSettings: View {
    @Environment(FileImportController.self) private var importer

    var body: some View {
        @Bindable var watcher = importer.watcher
        SettingsSection(
            title: "Watch folder",
            footer: "New or updated media files in this folder are transcribed automatically. Existing files and subfolders are skipped. Optional exports are saved next to the source without overwriting files."
        ) {
            SettingsRow(title: "Import automatically", error: watcher.issue) {
                if let directory = watcher.directory {
                    Text(verbatim: directory.lastPathComponent).lineLimit(1).help(directory.path)
                    Button("Stop") { watcher.stop() }
                } else {
                    Button("Choose Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let folder = panel.url {
                            Task { await watcher.choose(folder) }
                        }
                    }.disabled(watcher.choosing)
                }
            }
            if watcher.directory != nil {
                SettingsRow(title: "When finished", error: watcher.outputIssue) {
                    Picker("Export format", selection: $watcher.output) {
                        ForEach(WatchFolder.Output.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().fixedSize()
                }
            }
        }
    }
}
