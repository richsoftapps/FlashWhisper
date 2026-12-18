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
struct HomeView: View {
    /// Opens Settings on the Models pane.
    var onOpenModels: () -> Void

    @Environment(FileImportController.self) private var importer
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Dictation.createdAt, order: .reverse) private var dictations: [Dictation]
    @Query(sort: \ImportedFile.importedAt, order: .reverse) private var files: [ImportedFile]

    /// The open item: the id of an import job, which its saved file keeps as
    /// `importID`, so the detail screen survives the job finishing.
    @State private var openID: UUID?
    @State private var filter: HomeFilter = .all
    @State private var isDropTargeted = false
    @State private var pickerError: String?

    var body: some View {
        @Bindable var navigation = navigation
        Group {
            if let openID {
                ImportDetailView(
                    job: importer.jobs.first { $0.id == openID },
                    file: files.first { $0.importID == openID }
                ) {
                    self.openID = nil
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

    /// Dictations and imported files together, newest first, narrowed by the
    /// filter.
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

                if !importer.jobs.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(importer.jobs) { job in
                            ImportJobRow(job: job) {
                                openID = job.id
                            } onRetry: {
                                importer.retry(job.id)
                            } onRemove: {
                                importer.remove(job.id)
                            }
                        }
                    }
                }

                history
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var history: some View {
        if dictations.isEmpty, files.isEmpty {
            if importer.jobs.isEmpty {
                Text("Your dictations and imported files will appear here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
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
                                modelContext.delete(dictation)
                            }
                        case .file(let file):
                            ImportedFileRow(file: file) {
                                openID = file.stableID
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
