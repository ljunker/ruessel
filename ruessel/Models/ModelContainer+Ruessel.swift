import Foundation
import SwiftData

extension ModelContainer {
    /// Models that will be synchronized via iCloud once sync is enabled.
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
            // Switch to `.private("iCloud.<bundle-id>")` once the iCloud capability is set up.
            cloudKitDatabase: .none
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
