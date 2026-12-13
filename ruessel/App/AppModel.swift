import Foundation
import SwiftData
import Observation

/// What is selected in the sidebar.
enum SidebarItem: Hashable {
    case all
    case unread
    case starred
    case folder(PersistentIdentifier)
    case feed(PersistentIdentifier)
}

/// App-wide state: refreshing, subscribing and OPML import/export.
@Observable
final class AppModel {
    let container: ModelContainer
    private let refresher: FeedRefresher

    private(set) var isRefreshing = false
    var lastErrorMessage: String?
    /// Presents the "add feed" sheet (also triggered by the ⌘N menu command).
    var isAddingFeed = false

    init(container: ModelContainer) {
        self.container = container
        self.refresher = FeedRefresher(modelContainer: container)
    }

    private var context: ModelContext { container.mainContext }

    // MARK: Refresh

    func refresh(onlyFeedURL: String? = nil) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // Persist pending UI changes so the background context sees current states.
        try? context.save()
        await refresher.refresh(onlyFeedURL: onlyFeedURL)
    }

    /// Re-applies synced read/starred states to the local article cache.
    func applySyncedStates() async {
        await refresher.applyStates()
    }

    // MARK: Subscribing

    func isSubscribed(_ url: URL) -> Bool {
        let string = url.absoluteString
        let count = (try? context.fetchCount(FetchDescriptor<Feed>(predicate: #Predicate { $0.url == string }))) ?? 0
        return count > 0
    }

    @discardableResult
    func subscribe(url: URL, parsed: ParsedFeed, title: String? = nil, folder: Folder?) async -> Feed {
        let name = (title?.isEmpty == false ? title : nil) ?? parsed.title
        let feed = Feed(url: url.absoluteString, title: name, siteURL: parsed.siteURL, folder: folder)
        feed.feedDescription = parsed.description
        context.insert(feed)
        try? context.save()
        await refresh(onlyFeedURL: feed.url)
        return feed
    }

    func unsubscribe(_ feed: Feed) {
        let url = feed.url
        context.delete(feed)
        try? context.delete(model: Article.self, where: #Predicate { $0.feedURL == url && !$0.isStarred })
        try? context.save()
    }

    func delete(_ folder: Folder) {
        // Feeds survive and move to the top level (nullify rule).
        context.delete(folder)
        try? context.save()
    }

    // MARK: OPML

    /// Imports subscriptions from OPML data. Returns the number of new feeds.
    @discardableResult
    func importOPML(_ data: Data) async throws -> Int {
        let entries = try OPML.parse(data)
        let existingFeeds = try context.fetch(FetchDescriptor<Feed>())
        var known = Set(existingFeeds.map(\.url))
        var folders = Dictionary(try context.fetch(FetchDescriptor<Folder>()).map { ($0.name, $0) },
                                 uniquingKeysWith: { a, _ in a })
        var added = 0
        for entry in entries {
            guard let url = FeedFetcher.normalize(entry.feedURL), !known.contains(url.absoluteString) else { continue }
            var folder: Folder?
            if let name = entry.folder {
                if let existing = folders[name] {
                    folder = existing
                } else {
                    let created = Folder(name: name, sortIndex: folders.count)
                    context.insert(created)
                    folders[name] = created
                    folder = created
                }
            }
            context.insert(Feed(url: url.absoluteString, title: entry.title, siteURL: entry.siteURL, folder: folder))
            known.insert(url.absoluteString)
            added += 1
        }
        try context.save()
        await refresh()
        return added
    }

    func exportOPML() -> Data {
        let feeds = (try? context.fetch(FetchDescriptor<Feed>(sortBy: [SortDescriptor(\.title)]))) ?? []
        return OPML.export(feeds.map {
            OPMLEntry(title: $0.displayTitle, feedURL: $0.url, siteURL: $0.siteURL, folder: $0.folder?.name)
        })
    }
}

// MARK: - Article state changes

extension ModelContext {
    /// Updates read/starred on the cached article and on its synced `ArticleState`.
    func updateState(of article: Article, read: Bool? = nil, starred: Bool? = nil) {
        if let read { article.isRead = read }
        if let starred { article.isStarred = starred }

        let key = article.key
        let state = (try? fetch(FetchDescriptor<ArticleState>(predicate: #Predicate { $0.articleKey == key })))?.first
            ?? {
                let created = ArticleState(articleKey: key)
                insert(created)
                return created
            }()
        state.isRead = article.isRead
        state.isStarred = article.isStarred
        state.updatedAt = .now
    }

    func markAllRead(_ articles: [Article]) {
        for article in articles where !article.isRead {
            updateState(of: article, read: true)
        }
        try? save()
    }
}
