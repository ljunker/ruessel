import Foundation
import SwiftData

// MARK: - Synchronized models (iCloud-ready)
// CloudKit requires: default values for every attribute, optional relationships,
// no unique constraints. All synced models follow these rules.

/// A user-defined folder that groups feeds.
@Model
final class Folder {
    var name: String = ""
    var sortIndex: Int = 0
    @Relationship(deleteRule: .nullify, inverse: \Feed.folder)
    var feeds: [Feed]? = []

    init(name: String, sortIndex: Int = 0) {
        self.name = name
        self.sortIndex = sortIndex
    }
}

/// A subscribed feed.
@Model
final class Feed {
    var url: String = ""
    var title: String = ""
    var siteURL: String?
    var feedDescription: String?
    var addedAt: Date = Date.now
    var lastRefreshed: Date?
    var lastError: String?
    var folder: Folder?

    init(url: String, title: String, siteURL: String? = nil, folder: Folder? = nil) {
        self.url = url
        self.title = title
        self.siteURL = siteURL
        self.folder = folder
    }

    /// Host-based favicon guess, used for small icons in lists.
    var iconURL: URL? {
        guard let host = URL(string: siteURL ?? url)?.host() else { return nil }
        return URL(string: "https://\(host)/favicon.ico")
    }

    var displayTitle: String {
        title.isEmpty ? (URL(string: url)?.host() ?? url) : title
    }
}

/// Read / starred state of an article, keyed by a stable article key so it can be
/// synchronized independently of the (local-only) article cache.
@Model
final class ArticleState {
    var articleKey: String = ""
    var isRead: Bool = false
    var isStarred: Bool = false
    var updatedAt: Date = Date.now

    init(articleKey: String, isRead: Bool = false, isStarred: Bool = false) {
        self.articleKey = articleKey
        self.isRead = isRead
        self.isStarred = isStarred
    }
}

// MARK: - Local cache

/// A cached article. Lives only on this device; can always be re-fetched.
/// The read/starred flags are mirrored from `ArticleState` so lists can filter cheaply.
@Model
final class Article {
    #Index<Article>([\.key], [\.feedURL], [\.published])

    var key: String = ""
    var feedURL: String = ""
    var feedTitle: String = ""
    var title: String = ""
    var link: String?
    var author: String?
    var summary: String?
    var contentHTML: String?
    /// Full article text extracted from the original web page (reader mode), if loaded.
    var fullContentHTML: String?
    /// `ArticleExtractor.version` that produced `fullContentHTML`; older results are re-extracted.
    var fullContentVersion: Int = 0
    var imageURL: String?
    var published: Date = Date.now
    var fetchedAt: Date = Date.now
    var isRead: Bool = false
    var isStarred: Bool = false

    init(key: String, feedURL: String, feedTitle: String, title: String, link: String?,
         author: String?, summary: String?, contentHTML: String?, imageURL: String?, published: Date) {
        self.key = key
        self.feedURL = feedURL
        self.feedTitle = feedTitle
        self.title = title
        self.link = link
        self.author = author
        self.summary = summary
        self.contentHTML = contentHTML
        self.imageURL = imageURL
        self.published = published
    }
}
