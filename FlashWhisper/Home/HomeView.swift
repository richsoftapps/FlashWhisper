//
//  HomeView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// Which kind of transcript Home lists.
private enum HomeFilter: String, CaseIterable, Identifiable {
    case all
    case dictations
    case files

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .dictations: "Dictations"
        case .files: "Files"
        }
    }
}

/// One row of Home's list: a dictation or an imported file.
private enum HomeEntry: Identifiable {
    case dictation(Dictation)
    case file(ImportedFile)

    var id: PersistentIdentifier {
        switch self {
        case .dictation(let dictation): dictation.persistentModelID
        case .file(let file): file.persistentModelID
        }
    }

    var date: Date {
        switch self {
        case .dictation(let dictation): dictation.createdAt
        case .file(let file): file.importedAt
        }
    }
}

/// The Home page: the dictation and import tiles, anything that needs
/// attention, and everything transcribed so far, newest first. An imported
/// file opens its detail screen in place of the list.
///
/// The parts that change on their own, the running imports and the history,
/// are views of their own, so that progress reports several times a second
/// redraw only the rows they belong to.
struct HomeView: View {
    /// Opens Settings on the Models pane.
    var onOpenModels: () -> Void

    @Environment(FileImportController.self) private var importer
    @Environment(AppNavigation.self) private var navigation

    /// The open item: the id of an import job, which its saved file keeps as
    /// `importID`, so the detail screen survives the job finishing.
    @State private var openID: UUID?
    /// The dictation whose detail screen is open.
    @State private var openDictation: Dictation?
    @State private var isDropTargeted = false
    @State private var pickerError: String?

    var body: some View {
        @Bindable var navigation = navigation
        Group {
            if let openID {
                HomeDetail(id: openID) {
                    self.openID = nil
                }
            } else if let openDictation {
                DictationDetailView(dictation: openDictation) {
                    self.openDictation = nil
                }
            } else {
                list
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let dropped = urls.filter(\.isFileURL)
            importer.enqueue(dropped)
            return !dropped.isEmpty
        } isTargeted: {
            isDropTargeted = $0
        }
        .fileImporter(
            isPresented: $navigation.isImportPickerPresented,
            allowedContentTypes: FileImportController.contentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                pickerError = nil
                importer.enqueue(urls)
            case .failure(let error as CocoaError) where error.code == .userCancelled:
                break
            case .failure(let error):
                pickerError = error.localizedDescription
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Home")
                    .font(.title2.weight(.semibold))

                HStack(spacing: 12) {
                    DictateTile()
                    HomeTile(
                        title: "Import Files",
                        subtitle: "Audio or video, or drop it here",
                        symbolName: "square.and.arrow.down.fill"
                    ) {
                        navigation.isImportPickerPresented = true
                    } accessory: {
                        Keycap(label: "⌘O")
                    }
                }

                DictationNotices(onOpenModels: onOpenModels)

                if let pickerError {
                    Text(verbatim: pickerError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                HomeImportJobs { openID = $0 }
                HomeHistory { openID = $0 } onOpenDictation: { openDictation = $0 }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The detail screen of the import with the given id, whether it is still
/// running or already saved.
private struct HomeDetail: View {
    let id: UUID
    var onBack: () -> Void

    @Environment(FileImportController.self) private var importer
    @Query private var files: [ImportedFile]

    init(id: UUID, onBack: @escaping () -> Void) {
        self.id = id
        self.onBack = onBack
        _files = Query(filter: #Predicate<ImportedFile> { $0.importID == id })
    }

    var body: some View {
        ImportDetailView(job: importer.jobs.first { $0.id == id }, file: files.first, onBack: onBack)
    }
}

/// Imports that are waiting, running or failed. Shows nothing without any.
private struct HomeImportJobs: View {
    var onOpen: (UUID) -> Void

    @Environment(FileImportController.self) private var importer

    var body: some View {
        if !importer.jobs.isEmpty {
            VStack(spacing: 10) {
                ForEach(importer.jobs) { job in
                    ImportJobRow(job: job) {
                        onOpen(job.id)
                    } onPause: {
                        importer.pause(job.id)
                    } onRetry: {
                        importer.retry(job.id)
                    } onRemove: {
                        importer.remove(job.id)
                    }
                }
            }
        }
    }
}

/// Dictations and imported files together, newest first.
private struct HomeHistory: View {
    /// Opens the imported file with the given id.
    var onOpen: (UUID) -> Void
    var onOpenDictation: (Dictation) -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Dictation.createdAt, order: .reverse) private var dictations: [Dictation]
    @Query(sort: \ImportedFile.importedAt, order: .reverse) private var files: [ImportedFile]
    @State private var filter: HomeFilter = .all

    /// What the filter lets through.
    private var entries: [HomeEntry] {
        switch filter {
        case .all:
            (dictations.map(HomeEntry.dictation) + files.map(HomeEntry.file)).sorted { $0.date > $1.date }
        case .dictations:
            dictations.map(HomeEntry.dictation)
        case .files:
            files.map(HomeEntry.file)
        }
    }

    var body: some View {
        if dictations.isEmpty, files.isEmpty {
            Text("Your dictations and imported files will appear here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        } else {
            let entries = entries
            VStack(alignment: .leading, spacing: 10) {
                // Nothing to narrow down while there is only one kind.
                if !dictations.isEmpty, !files.isEmpty {
                    Picker("Show", selection: $filter) {
                        ForEach(HomeFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .padding(.bottom, 2)
                }

                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in
                        switch entry {
                        case .dictation(let dictation):
                            DictationRow(dictation: dictation) {
                                onOpenDictation(dictation)
                            } onDelete: {
                                dictation.delete()
                            }
                        case .file(let file):
                            ImportedFileRow(file: file) {
                                onOpen(file.stableID)
                            }
                        }
                    }
                }

                Text("\(entries.count) Recordings")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }
            .onChange(of: dictations.isEmpty || files.isEmpty) { _, hasOneKind in
                // The picker is gone, so a filter left on the empty kind would
                // hide everything with no way back.
                if hasOneKind { filter = .all }
            }
        }
    }
}

#Preview {
    HomeView {}
        .modelContainer(try! .inMemory())
        .environment(SpeechModelManager(engines: []))
        .environment(AppNavigation())
        .frame(width: 720, height: 620)
}
