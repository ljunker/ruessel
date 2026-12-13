import Foundation

nonisolated enum FeedFetchError: LocalizedError {
    case invalidURL
    case http(Int)
    case noFeedFound
    /// The site is known to no longer offer feeds.
    case discontinued(service: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Die Adresse ist ungültig."
        case .http(let code): "Der Server antwortete mit Fehler \(code)."
        case .noFeedFound: "Unter dieser Adresse wurde kein Feed gefunden."
        case .discontinued(_, let reason): reason
        }
    }
}

/// Sites that used to offer feeds but have shut them down, so we can explain
/// the situation instead of showing a cryptic HTTP error.
nonisolated enum DiscontinuedFeedService {
    static func check(_ url: URL) -> FeedFetchError? {
        guard let host = url.host()?.lowercased() else { return nil }
        let isReddit = ["reddit.com", "redd.it", "redditmedia.com"].contains {
            host == $0 || host.hasSuffix("." + $0)
        }
        if isReddit {
            return .discontinued(
                service: "Reddit",
                reason: "Reddit bietet seit November 2026 keine RSS-Feeds mehr an – auch nicht für Subreddits. Rüssel kann Reddit deshalb leider nicht abonnieren. Tipp: Viele Beiträge verlinken auf Seiten mit eigenem Feed, und Lemmy-Communities haben weiterhin RSS."
            )
        }
        return nil
    }
}

/// Downloads feeds and discovers feed URLs from regular web pages.
nonisolated struct FeedFetcher: Sendable {
    var session: URLSession = .shared

    /// Normalizes user input like "heise.de" or "feed://…" into an http(s) URL.
    static func normalize(_ input: String) -> URL? {
        var string = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }
        if string.hasPrefix("feed://") {
            string = "https://" + string.dropFirst("feed://".count)
        } else if !string.contains("://") {
            string = "https://" + string
        }
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return url
    }

    func download(_ url: URL) async throws -> Data {
        try await downloadWithFinalURL(url).data
    }

    /// Downloads `url` and also returns the URL after redirects.
    func downloadWithFinalURL(_ url: URL) async throws -> (data: Data, finalURL: URL) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Ruessel/1.0 (RSS Reader)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/atom+xml, application/feed+json, application/xml;q=0.9, text/html;q=0.8, */*;q=0.5",
                         forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FeedFetchError.http(http.statusCode)
        }
        return (data, response.url ?? url)
    }

    func fetch(_ url: URL) async throws -> ParsedFeed {
        if let error = DiscontinuedFeedService.check(url) { throw error }
        return try FeedParser.parse(try await download(url))
    }

    /// Resolves user input to a feed: either the URL is a feed itself, or it is a web page
    /// that advertises a feed via `<link rel="alternate">`.
    func discover(_ input: String) async throws -> (url: URL, feed: ParsedFeed) {
        guard let url = Self.normalize(input) else { throw FeedFetchError.invalidURL }
        if let error = DiscontinuedFeedService.check(url) { throw error }
        let (data, finalURL) = try await downloadWithFinalURL(url)
        if let feed = try? FeedParser.parse(data) {
            return (url, feed)
        }
        let html = String(decoding: data, as: UTF8.self)
        for candidate in Self.feedLinks(inHTML: html, baseURL: finalURL) {
            if let feed = try? await fetch(candidate) {
                return (candidate, feed)
            }
        }
        // Common fallbacks for sites without <link> tags.
        for path in ["/feed", "/rss", "/feed.xml", "/rss.xml", "/atom.xml", "/index.xml"] {
            if let candidate = URL(string: path, relativeTo: finalURL)?.absoluteURL,
               let feed = try? await fetch(candidate) {
                return (candidate, feed)
            }
        }
        throw FeedFetchError.noFeedFound
    }

    /// Extracts advertised feed URLs from an HTML page.
    static func feedLinks(inHTML html: String, baseURL: URL) -> [URL] {
        let types = ["application/rss+xml", "application/atom+xml", "application/feed+json", "application/json"]
        var result: [URL] = []
        for match in html.matches(of: /<link\b[^>]*>/.ignoresCase()) {
            let tag = String(match.0)
            guard let rel = attribute("rel", in: tag), rel.lowercased().contains("alternate"),
                  let type = attribute("type", in: tag), types.contains(type.lowercased()),
                  let href = attribute("href", in: tag),
                  let url = URL(string: href, relativeTo: baseURL)?.absoluteURL else { continue }
            result.append(url)
        }
        return result
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = try? Regex<(Substring, Substring)>("\(name)\\s*=\\s*[\"']([^\"']*)[\"']").ignoresCase()
        guard let pattern, let match = tag.firstMatch(of: pattern) else { return nil }
        return String(match.1)
    }
}
