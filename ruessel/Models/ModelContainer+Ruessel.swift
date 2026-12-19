import Foundation
import SwiftData

extension ModelContainer {
    /// CloudKit container used for syncing (must match the app's iCloud entitlement).
    static let cloudKitContainerID = "iCloud.de.kryptikk.ruessel"

    /// Models that are synchronized via iCloud (private database).
    static let syncedModels: [any PersistentModel.Type] = [Folder.self, Feed.self, ArticleState.self, EpisodeState.self]
    /// Models that are cached locally on each device only.
    static let localModels: [any PersistentModel.Type] = [Article.self, Episode.self]

    /// Creates the app's container with two stores: a "Cloud" store for subscriptions
    /// and article states, and a local-only "Cache" store for article contents.
    /// - Parameter inMemory: Use in-memory storage (previews and tests).
    static func ruessel(inMemory: Bool = false) throws -> ModelContainer {
        let cloud = ModelConfiguration(
            "Cloud",
            schema: Schema(syncedModels),
            isStoredInMemoryOnly: inMemory,
            // In-memory containers (previews, tests) never sync. Without an iCloud account
            // the store simply works locally.
            cloudKitDatabase: inMemory ? .none : .private(cloudKitContainerID)
        )
        let cache = ModelConfiguration(
            "Cache",
            schema: Schema(localModels),
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: Schema(syncedModels + localModels),
            configurations: cloud, cache
        )
    }
}
