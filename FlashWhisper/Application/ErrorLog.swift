//
//  ErrorLog.swift
//  FlashWhisper
//

import Foundation
import OSLog

/// Writes what went wrong to a file, while "Error logging" is on in Settings,
/// so it can be sent along with a report. Never what was said or transcribed.
nonisolated enum ErrorLog {
    /// ~/Library/Logs/FlashWhisper/Errors.log, where Console also looks.
    static var fileURL: URL {
        URL.libraryDirectory
            .appending(path: "Logs", directoryHint: .isDirectory)
            .appending(path: "FlashWhisper", directoryHint: .isDirectory)
            .appending(path: "Errors.log")
    }

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.errorLogging)
    }

    /// - Parameter area: The part of the app that failed, such as "Dictation".
    static func record(_ error: any Error, in area: String) {
        guard !(error is CancellationError) else { return }
        // `error` itself names the type and case, which the description for
        // the user leaves out.
        record("\(error.localizedDescription) (\(String(reflecting: error)))", in: area)
    }

    static func record(_ message: String, in area: String) {
        logger.error("\(area, privacy: .public): \(message, privacy: .public)")
        guard isEnabled else { return }
        let line = "\(Date.now.formatted(.iso8601)) [\(version)] \(area): \(message)\n"
        queue.async { append(line) }
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "FlashWhisper", category: "errors")
    /// One at a time, so lines do not run into each other.
    private static let queue = DispatchQueue(label: "ErrorLog", qos: .utility)
    /// Past this the file starts over, keeping the previous one beside it.
    private static let maximumSize = 1_000_000

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private static func append(_ line: String) {
        let url = fileURL
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = url.path(percentEncoded: false)
        if let size = (try? manager.attributesOfItem(atPath: path))?[.size] as? Int, size > maximumSize {
            let previous = url.deletingPathExtension().appendingPathExtension("previous.log")
            try? manager.removeItem(at: previous)
            try? manager.moveItem(at: url, to: previous)
        }
        if !manager.fileExists(atPath: path) {
            manager.createFile(atPath: path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
