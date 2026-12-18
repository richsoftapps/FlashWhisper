//
//  AppModelContainer.swift
//  FlashWhisper
//

import Foundation
import SwiftData

extension ModelContainer {
    /// The app's on-disk store.
    static func app() throws -> ModelContainer {
        // The app is not sandboxed, so SwiftData's default location is the
        // shared ~/Library/Application Support/default.store, which other
        // processes also use. Keep the store in a folder of our own.
        let directory = URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "FlashWhisper", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let configuration = ModelConfiguration(
            schema: Schema(versionedSchema: CurrentSchema.self),
            url: directory.appending(path: "FlashWhisper.store"),
            cloudKitDatabase: .none
        )
        return try make(configuration)
    }

    /// An empty store that lives only in memory, for previews and tests.
    static func inMemory() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            schema: Schema(versionedSchema: CurrentSchema.self),
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try make(configuration)
    }

    private static func make(_ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: CurrentSchema.self),
            migrationPlan: AppMigrationPlan.self,
            configurations: configuration
        )
    }
}
