//
//  ModelFileDownloader.swift
//  FlashWhisper
//

import Foundation

/// Downloads a fixed list of model files from a plain web host, for models
/// that are not fetched through a model hub.
nonisolated enum ModelFileDownloader {
    struct File: Sendable {
        /// Path below both the base URL and the destination folder.
        let path: String
        /// Size in bytes, for progress and to catch a cut-off download.
        let size: Int64
        /// Number of pieces the host keeps the file in, where it is too large
        /// to be uploaded there as one. The pieces are named after the file,
        /// with `.part0`, `.part1` and so on added, and joined after download.
        var parts = 1
    }

    /// Fetches the files one after another. Stops and throws when the calling
    /// task is cancelled.
    /// - Parameter onProgress: Called with a fraction from 0 to 1, on any thread.
    @concurrent
    static func download(
        _ files: [File], from base: URL, to directory: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let total = Double(max(files.reduce(0) { $0 + $1.size }, 1))
        var finished: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let destination = directory.appending(path: file.path)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            if file.parts == 1 {
                let before = finished
                try await fetch(base.appending(path: file.path), to: destination) { received in
                    onProgress(Double(before + min(received, file.size)) / total)
                }
            } else {
                try? FileManager.default.removeItem(at: destination)
                guard FileManager.default.createFile(atPath: destination.path(percentEncoded: false), contents: nil) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let whole = try FileHandle(forWritingTo: destination)
                defer { try? whole.close() }
                var joined: Int64 = 0
                for part in 0..<file.parts {
                    try Task.checkCancellation()
                    let piece = destination.appendingPathExtension("part\(part)")
                    let before = finished + joined
                    let limit = finished + file.size
                    try await fetch(base.appending(path: "\(file.path).part\(part)"), to: piece) { received in
                        onProgress(Double(min(before + received, limit)) / total)
                    }
                    defer { try? FileManager.default.removeItem(at: piece) }
                    let reader = try FileHandle(forReadingFrom: piece)
                    defer { try? reader.close() }
                    while let data = try reader.read(upToCount: 8 << 20), !data.isEmpty {
                        try whole.write(contentsOf: data)
                        joined += Int64(data.count)
                    }
                }
            }
            let size = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard size.map(Int64.init) == file.size else { throw URLError(.cannotParseResponse) }
            finished += file.size
            onProgress(Double(finished) / total)
        }
    }

    private static func fetch(
        _ url: URL, to destination: URL, onBytes: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let running = RunningDownload()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let task = URLSession.shared.downloadTask(with: url) { location, response, error in
                    // The temporary file is gone once this returns, so it is
                    // moved into place here.
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let location, (response as? HTTPURLResponse)?.statusCode == 200 else {
                            throw URLError(.badServerResponse)
                        }
                        try? FileManager.default.removeItem(at: destination)
                        try FileManager.default.moveItem(at: location, to: destination)
                    })
                }
                let observation = task.observe(\.countOfBytesReceived) { task, _ in
                    onBytes(task.countOfBytesReceived)
                }
                running.start(task, observation: observation)
            }
        } onCancel: {
            running.cancel()
        }
    }

    /// Holds a download so it can be cancelled from outside, including when
    /// the cancellation arrives before the download has started.
    private final class RunningDownload: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var observation: NSKeyValueObservation?
        private var isCancelled = false

        func start(_ task: URLSessionDownloadTask, observation: NSKeyValueObservation) {
            lock.lock()
            self.task = task
            self.observation = observation
            let cancelled = isCancelled
            lock.unlock()
            // A cancelled task still calls its completion handler, with an error.
            if cancelled { task.cancel() }
            task.resume()
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let task = task
            lock.unlock()
            task?.cancel()
        }
    }
}
