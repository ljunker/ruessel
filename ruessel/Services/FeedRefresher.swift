import Foundation
import SwiftData

/// Refreshes feeds in the background and writes new articles into the local cache.
@ModelActor
actor FeedRefresher {
    /// Articles older than this are removed (unless starred) and not re-imported.
    static let retention: TimeInterval = 60 * 60 * 24 * 30
    /// The newest articles of each feed are always kept, so slow feeds never look empty.
    static let minimumPerFeed = 20
    private static let maxConcurrentDownloads = 6

    struct Result: Sendable {
        var newArticles = 0
        var failedFeeds = 0
    }

    private struct FeedRef: Sendable {
        let id: PersistentIdentifier
        let url: String
        let title: String
        let isPodcast: Bool
    }

    /// Refreshes all feeds, or only the feed with the given URL.
    @discardableResult
    func refresh(onlyFeedURL: String? = nil) async -> Result {
        let feeds: [FeedRef]
        do {
            var descriptor = FetchDescriptor<Feed>()
            if let onlyFeedURL {
                descriptor.predicate = #Predicate { $0.url == onlyFeedURL }
            }
            feeds = try modelContext.fetch(descriptor).map { FeedRef(id: $0.persistentModelID, url: $0.url, title: $0.title, isPodcast: $0.isPodcast) }
        } catch {
            return Result()
        }

        let fetcher = FeedFetcher()
        var result = Result()

        // Download with limited parallelism; process results serially on this actor.
        await withTaskGroup(of: (FeedRef, Swift.Result<ParsedFeed, any Error>).self) { group in
            var iterator = feeds.makeIterator()
            func addNext() {
                guard let feed = iterator.next() else { return }
                group.addTask {
                    guard let url = URL(string: feed.url) else { return (feed, .failure(FeedFetchError.invalidURL)) }
                    do { return (feed, .success(try await fetcher.fetch(url))) }
                    catch { return (feed, .failure(error)) }
                }
            }
            for _ in 0..<Self.maxConcurrentDownloads { addNext() }
            for await (feed, outcome) in group {
                switch outcome {
                case .success(let parsed):
                    result.newArticles += store(parsed, for: feed)
                case .failure(let error):
                    result.failedFeeds += 1
                    markFailed(feed, error: error)
                }
                addNext()
            }
        }

        applyStates()
        prune()
        try? modelContext.save()
        return result
    }

    /// Inserts articles (or podcast episodes) that are not cached yet. Returns the number of new items.
    private func store(_ parsed: ParsedFeed, for ref: FeedRef) -> Int {
        let feedURL = ref.url
        var isPodcast = ref.isPodcast
        if let feed = modelContext.model(for: ref.id) as? Feed {
            if feed.title.isEmpty, !parsed.title.isEmpty { feed.title = parsed.title }
            if feed.siteURL == nil { feed.siteURL = parsed.siteURL }
            if let image = parsed.imageURL { feed.imageURL = image }
            // Detect podcasts on every refresh, not just the first: OPML imports carry no flag,
            // and a feed synced from another device may arrive (or be refreshed) before its
            // `isPodcast` flag does. Uses the live model value rather than the snapshot.
            if !feed.isPodcast, parsed.isPodcast {
                feed.isPodcast = true
            }
            isPodcast = feed.isPodcast
            feed.lastRefreshed = .now
            feed.lastError = nil
        }
        let feedTitle = parsed.title.isEmpty ? ref.title : (ref.title.isEmpty ? parsed.title : ref.title)
        if isPodcast {
            return storeEpisodes(parsed, feedURL: feedURL, feedTitle: feedTitle)
        }

        let existing = (try? modelContext.fetch(FetchDescriptor<Article>(predicate: #Predicate { $0.feedURL == feedURL }))) ?? []
        var knownKeys = Set(existing.map(\.key))
        let cutoff = Date.now.addingTimeInterval(-Self.retention)
        var inserted = 0

        let items = parsed.items
            .map { (item: $0, published: min($0.published ?? .now, .now)) }
            .sorted { $0.published > $1.published }

        for (index, entry) in items.enumerated() {
            let item = entry.item
            let published = entry.published
            let key = item.key(feedURL: feedURL)
            guard !knownKeys.contains(key),
                  published >= cutoff || index < Self.minimumPerFeed else { continue }
            knownKeys.insert(key)
            let article = Article(
                key: key, feedURL: feedURL, feedTitle: feedTitle, title: item.title,
                link: item.link, author: item.author, summary: item.summary.map(HTMLText.plain),
                contentHTML: item.contentHTML ?? item.summary, imageURL: item.imageURL, published: published
            )
            modelContext.insert(article)
            inserted += 1
        }
        return inserted
    }

    /// Inserts episodes that are not cached yet. Podcasts keep their whole archive,
    /// so there is no age cutoff here.
    private func storeEpisodes(_ parsed: ParsedFeed, feedURL: String, feedTitle: String) -> Int {
        let existing = (try? modelContext.fetch(FetchDescriptor<Episode>(predicate: #Predicate { $0.feedURL == feedURL }))) ?? []
        var knownKeys = Set(existing.map(\.key))
        var inserted = 0
        for item in parsed.items {
            guard let audioURL = item.audioURL else { continue }
            let key = item.key(feedURL: feedURL)
            guard !knownKeys.contains(key) else { continue }
            knownKeys.insert(key)
            let notes = item.contentHTML ?? item.summary
            let episode = Episode(
                key: key, feedURL: feedURL, feedTitle: feedTitle, title: item.title, link: item.link,
                summary: item.summary.map(HTMLText.plain), notesHTML: notes,
                audioURL: audioURL, audioType: item.audioType, duration: item.duration,
                imageURL: item.imageURL ?? parsed.imageURL, published: min(item.published ?? .now, .now)
            )
            modelContext.insert(episode)
            inserted += 1
        }
        return inserted
    }

    private func markFailed(_ ref: FeedRef, error: any Error) {
        guard let feed = modelContext.model(for: ref.id) as? Feed else { return }
        feed.lastError = error.localizedDescription
        feed.lastRefreshed = .now
    }

    /// Mirrors read/starred and playback states (possibly synced from other devices) onto cached items.
    func applyStates() {
        defer { if modelContext.hasChanges { try? modelContext.save() } }
        applyEpisodeStates()
        guard let states = try? modelContext.fetch(FetchDescriptor<ArticleState>()),
              let articles = try? modelContext.fetch(FetchDescriptor<Article>()) else { return }
        let byKey = Dictionary(states.map { ($0.articleKey, $0) }, uniquingKeysWith: { a, b in
            a.updatedAt >= b.updatedAt ? a : b
        })
        for article in articles {
            guard let state = byKey[article.key] else { continue }
            if article.isRead != state.isRead { article.isRead = state.isRead }
            if article.isStarred != state.isStarred { article.isStarred = state.isStarred }
        }
    }

    private func applyEpisodeStates() {
        guard let states = try? modelContext.fetch(FetchDescriptor<EpisodeState>()), !states.isEmpty,
              let episodes = try? modelContext.fetch(FetchDescriptor<Episode>()) else { return }
        let byKey = Dictionary(states.map { ($0.episodeKey, $0) }, uniquingKeysWith: { a, b in
            a.updatedAt >= b.updatedAt ? a : b
        })
        for episode in episodes {
            guard let state = byKey[episode.key] else { continue }
            if episode.position != state.position { episode.position = state.position }
            if episode.isPlayed != state.isPlayed { episode.isPlayed = state.isPlayed }
        }
    }

    /// Removes old articles, articles of unsubscribed feeds and stale states.
    /// Episodes are only removed (with their files) once their podcast is unsubscribed.
    private func prune() {
        let cutoff = Date.now.addingTimeInterval(-Self.retention)
        let allFeeds = (try? modelContext.fetch(FetchDescriptor<Feed>())) ?? []
        let subscribed = Set(allFeeds.map(\.url))
        // Podcasts store episodes, not articles; leftover articles (e.g. cached before the
        // podcast flag arrived via sync) are dropped.
        let podcasts = Set(allFeeds.filter(\.isPodcast).map(\.url))
        let articles = (try? modelContext.fetch(FetchDescriptor<Article>(
            sortBy: [SortDescriptor(\.published, order: .reverse)]))) ?? []
        for (feedURL, feedArticles) in Dictionary(grouping: articles, by: \.feedURL) {
            let isSubscribed = subscribed.contains(feedURL) && !podcasts.contains(feedURL)
            for (index, article) in feedArticles.enumerated() where !article.isStarred {
                let keep = isSubscribed && (article.published >= cutoff || index < Self.minimumPerFeed)
                if !keep { modelContext.delete(article) }
            }
        }
        let episodes = (try? modelContext.fetch(FetchDescriptor<Episode>())) ?? []
        for episode in episodes where !subscribed.contains(episode.feedURL) {
            EpisodeFiles.remove(episode.localFileName)
            modelContext.delete(episode)
        }
        let stateCutoff = Date.now.addingTimeInterval(-Self.retention * 2)
        try? modelContext.delete(model: ArticleState.self, where: #Predicate {
            !$0.isStarred && $0.updatedAt < stateCutoff
        })
    }
}
